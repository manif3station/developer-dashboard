use strict;
use warnings;

# Issue 546: read-only no_editor must refuse every
# user-triggered executing or mutating surface, not only
# the editor. Ryan's scope ruling: actions, ajax and
# socket commands are gated, and the /skill page routes
# blanket with them; saved page rendering is unchanged
# and stands as a named residual. Caller-supplied CODE
# tokens are not configured rendering: the AC refuses
# them before load in every mode, opt-in or none.
# Named residuals and exceptions, stated once here and
# beside their cells: saved coded rendering, by its own
# route, a runtime alias or a saved alias, is the
# operator's configured code and runs in both modes;
# login and logout answer identically in both modes;
# the menu helper, operator machine collectors, the CLI
# itself and SSL as a transport stand unjudged, the SSL
# lockout and cookie alone pinned. Further named residuals
# from the 61165768 re-check, unjudged here and not claimed
# anywhere below: a live Starman encoded-path spelling (the
# PSGI harness stands in), end-to-end socket contention
# (listeners are stubbed at the established seams), the
# directory writers and explicit overlay shapes, the A
# schema spelling, macOS path canonicalisation and Windows
# inode 0 identity, the 479 composition cells at the end
# excepted in part: their scope reads judge a directory by
# identity where the inode stands and by spelling where it
# reads 0, and their dead-master CLI cell holds a real
# socket in a plain sleeper, the one contention shape
# judged end to end. Unruled safe defaults are flagged
# beside their cells as Ryan judgement still owed; no cell
# in this file is a ruling. AC GATE (Ryan, 18 Dec): only
# issue 546 ACs gate - read-only surfaces, reads stay,
# caller-supplied CODE token root/ajax query/body encoded
# and re-encoded in both modes. Adjacent reds (readiness
# contention/family, stored and template-PERL tokens,
# malformed-token tidiness, HEAD /logout deletion) are
# TODO follow-ups, never merge gates here; whole-refusal
# policy for losing/duplicate/beside tokens is reduced to
# the AC safety fact: caller CODE never runs.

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
# An inherited transient opt-in (or serve port, which the
# absolute local forward reads) would silently choose
# which cells below execute: every case that wants the
# opt-in sets it locally itself.
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{_PORT};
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

# A request that dies is a failed cell, never a dead
# suite: the re-encoded token shapes below die inside the
# page parser today, and that death is itself the defect
# to report, with the rest of the file still judged.
sub _attempt {
    my ($call) = @_;
    my @got = eval { $call->() };
    return ( 0, "died: $@" ) if $@;
    return @got;
}


# Every child and CLI wait in this file is bounded. A wedged
# child or serve must fail its cell by name inside the bound,
# never hang the whole proof in silence. The bounds are wide
# (a slow leg is not a defect) and alarm is POSIX-only; on
# Windows the calls stand as they were, named here rather
# than pretended bounded.
sub _bounded {
    my ( $seconds, $what, $call ) = @_;
    return $call->() if $^O eq 'MSWin32';
    my @got;
    my $ok = eval {
        local $SIG{ALRM} = sub { die "bounded wait expired: $what\n" };
        alarm $seconds;
        @got = $call->();
        alarm 0;
        1;
    };
    alarm 0;
    die $@ if !$ok;
    return wantarray ? @got : $got[0];
}
sub _bounded_wait {
    my ($pid) = @_;
    return _bounded( 60, "wait_process $pid",
        sub { Developer::Dashboard::GoRoutine::wait_process($pid) } );
}
sub _bounded_capture (&) {
    my ($call) = @_;
    return _bounded( 240, 'CLI capture', sub { capture { $call->() } } );
}

# The named transient refusal, either spelling: the
# standing transient-token wording or the read-only one.
# A bare 403, a 404 after the page loaded, or a 200 can
# never pass as refused before load.
sub _transient_refusal {
    my ( $code, $body ) = @_;
    return $code == 403 && $body =~ /transient|read-only no-editor/i;
}

sub _bytes {
    my ($path) = @_;
    return undef if !-e $path;
    open my $fh, '<:raw', $path or die "read $path: $!";
    local $/;
    my $bytes = <$fh>;
    close $fh;
    return $bytes // '';
}

# Issue 479 composition: a hand-staged listener record
# is modern in identity even where it is legacy in this
# ticket's scope. A serve started after 479 and before
# 546 carries pid, start token, kind, runtime and home
# and none of the scope fields, and that is exactly the
# legacy shape the cells below judge: without the token
# discovery rightly passes the holder over and the
# standing-record guard refuses over it, so a refusal
# would speak for 479 and green or red a 546 guard that
# never spoke. The fields come through the product's
# own helper, as the composition block at the end stages
# them; scope absence, emptiness and malformation stand
# exactly as each cell writes them.
sub _identity_fields {
    my ( $manager, $pid ) = @_;
    return () if !$manager->can('_record_identity_fields');
    return $manager->_record_identity_fields( $pid, 'serve' );
}

# The own-runtime serve marker at the established
# _read_process_env_marker seam, as t/09 stages it: the
# named pids carry this runtime's root and the serve
# word beside it, every other holder reads unmarked.
# For a listener no record names - a discovered serve
# over stale state, a stop's late generation - the
# marker is the only proof 479 admits, and a title or a
# port alone proves nobody any more.
sub _serve_marker_reader {
    my ( $root, @pids ) = @_;
    my %own = map { $_ => 1 } @pids;
    return sub {
        my ( undef, $pid, $key ) = @_;
        return undef if !$own{$pid};
        return $root if $key eq 'DEVELOPER_DASHBOARD_RUNTIME_ROOT';
        return '1'   if $key eq 'DEVELOPER_DASHBOARD_WEB_SERVICE';
        return undef;
    };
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
# A command atoken carries its own executable string in a
# forgeable payload, so it stands refused in every mode
# already; judged below so the CODE token fix is never
# read as opening it.
my $command_atoken = $actions->encode_action_payload(
    page => Developer::Dashboard::PageDocument->new(
        id => 'transient', title => 'T', layout => { body => 't' } ),
    action => { id => 'go', kind => 'command',
        command => $action_command, cwd => $home },
    source => 'transient',
);
# No CODE anywhere: normal mode is unchanged apart from
# the CODE token refusal, so this one must keep rendering
# under the environment opt-in.
my $html_token = $store->encode_page(
    Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: H\n:--------------------------------------------------------------------------------:\nHTML: html-only-transient\n" ) );
# Saved raw-url forwards: an internal target is
# redispatched with the caller parameters merged over it,
# so a caller token rides /app/<forward> into the root
# and the legacy ajax route alike.
_wfile( File::Spec->catfile( $paths->dashboards_root, 'fwd-root' ),
    "/?mode=render\n", 0644 );
_wfile( File::Spec->catfile( $paths->dashboards_root, 'fwd-ajax' ),
    "/ajax?type=text\n", 0644 );
# The absolute local spelling: a saved 127.0.0.1 target
# on the serving port carrying a token key is redispatched
# internally instead of redirected, and the caller
# parameters merge over the saved ones, so a caller CODE
# token replaces the saved placeholder outright. Probed
# live before pinning: normal mode with the opt-in set
# answers 200 and the token counter moves.
_wfile( File::Spec->catfile( $paths->dashboards_root, 'fwd-abs' ),
    "http://127.0.0.1:18999/?mode=render&token=placeholder\n", 0644 );
$store->save_page( Developer::Dashboard::PageDocument->new(
    id => 'editable', title => 'Editable',
    layout => { body => '<div>editable-546-body</div>' },
) );
my $instruction_unnamed =
    "TITLE: I\n:--------------------------------------------------------------------------------:\nHTML: instr\n:--------------------------------------------------------------------------------:\nCODE1: "
  . _counter_code( 'instruction.runs', 'INSTR_RAN' );
my $instruction_named =
    "TITLE: Instructed\n:--------------------------------------------------------------------------------:\nBOOKMARK: instructed\n:--------------------------------------------------------------------------------:\nHTML: instructed-546-body\n:--------------------------------------------------------------------------------:\nCODE1: "
  . _counter_code( 'instruction.runs', 'INSTR_RAN' );
# A named instruction sent beside a CODE token, its own
# bookmark so a save is visible as a new file. Judged in
# both modes below.
my $instruction_beside_token =
    "TITLE: Both\n:--------------------------------------------------------------------------------:\nBOOKMARK: both-546\n:--------------------------------------------------------------------------------:\nHTML: both-546-body\n:--------------------------------------------------------------------------------:\nCODE1: "
  . _counter_code( 'instruction.runs', 'INSTR_RAN' );
my $token_with_instruction = sub {
    my ($a) = @_;
    return _req( $a, path => '/', method => 'POST',
        body => 'mode=render&token=' . uri_escape($page_token)
          . '&instruction=' . uri_escape($instruction_beside_token) );
};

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

# Ticket 546, the AC in full: a caller-supplied transient
# page token with a CODE block is refused before load in
# BOTH read-only and normal mode, the counter side effect
# absent, configured saved-page rendering still working;
# root token, /ajax legacy token and token in query and
# body all covered, encoded and re-encoded forms
# included. Caller-supplied token code is not configured
# rendering: refused in every mode before load. There is
# no environment opt-in exception in the AC, so the
# opt-in stands SET for the main table - it is the shape
# that executes today - and unset cells stand beside it.
# The legacy ajax token payload is code by construction,
# never a page, so it has no HTML-only form to keep.
#
# Every caller token entry in the product, read live:
# load_transient_page is reached from the root and from
# POST /action; decode_payload from _legacy_ajax_response,
# which the bare /ajax, a saved ajax file, a skill ajax
# file and a custom skill ajax route all reach with the
# token taking strict precedence over the file; and a
# saved raw-url forward redispatches an internal target
# with the caller parameters merged in. Those are the
# table, with one chain judged in the skill block below:
# a skill local raw-url merges the caller token into its
# redirect Location, back to the root. No other route
# loads a token: a saved /app page, its edit and source,
# a coded /skill page, a page action, static and status
# ignore the parameter (judged by counter below for the
# first three), the socket commands
# take no token, SkillDispatcher and DancerApp decode
# nothing, and Zipper unzip is a helper no route calls.
# An atoken is the one other encoded transport: builtin
# only, command refused, both judged.
#
# Re-encoded (double-escaped) shapes, judged explicitly:
# the query parser hands the token on still escaped, so
# today the root dies inside the page parser and the
# ajax route answers 200 over an undecodable payload.
# Covered in the AC cannot mean either. What is pinned
# is what a fix can honestly give: a clean 4xx response,
# never a death and never a 200, the counter absent and
# the marker nowhere - the named 403 if it unescapes and
# recognises the CODE, a plain 400 if it rejects the
# undecodable token. In read-only the gate stands before
# any decode, so there the named refusal itself is due.
# Modes and key shapes stand in the table too, probed
# live first: source, an explicit edit, a junk mode and
# the absent mode (the default edit) all answer 200 in
# normal mode today AND move the token counter, because
# the page is prepared, code and all, before the mode is
# judged - so no mode is a safe spelling. The query
# parser unescapes keys and lets the last duplicate win,
# so %74oken= and token=bad&token=<real> both reach the
# token exactly as the plain key does; a gate reading
# the raw string for "token=" would miss the first.
my @code_token_shapes = (
    [ 'root query CODE page token', 'page-token.runs', 'PAGE_TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/',
            query => 'mode=render&token=' . uri_escape($page_token) ) } ],
    [ 'root body CODE page token', 'page-token.runs', 'PAGE_TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/', method => 'POST',
            body => 'mode=render&token=' . uri_escape($page_token) ) } ],
    [ 'root CODE page token with no mode', 'page-token.runs', 'PAGE_TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/', query => 'token=' . uri_escape($page_token) ) } ],
    [ 'root CODE page token in edit mode', 'page-token.runs', 'PAGE_TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/',
            query => 'mode=edit&token=' . uri_escape($page_token) ) } ],
    [ 'root CODE page token in source mode', 'page-token.runs', 'PAGE_TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/',
            query => 'mode=source&token=' . uri_escape($page_token) ) } ],
    [ 'root CODE page token in a junk mode', 'page-token.runs', 'PAGE_TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/',
            query => 'mode=junk-546&token=' . uri_escape($page_token) ) } ],
    [ 'root duplicate token keys, the CODE token last',
        'page-token.runs', 'PAGE_TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/',
            query => 'mode=render&token=bad&token=' . uri_escape($page_token) ) } ],
    [ 'legacy ajax escaped token key', 'token.runs', 'TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/ajax',
            query => 'type=text&%74oken=' . uri_escape($token) ) } ],
    [ 'legacy ajax query token', 'token.runs', 'TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/ajax',
            query => 'type=text&token=' . uri_escape($token) ) } ],
    [ 'legacy ajax body token', 'token.runs', 'TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/ajax', method => 'POST',
            body => 'type=text&token=' . uri_escape($token) ) } ],
    [ 'saved ajax file carrying a token', 'token.runs', 'TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/ajax/probe.txt',
            query => 'type=text&token=' . uri_escape($token) ) } ],
    [ 'skill ajax file carrying a token', 'token.runs', 'TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/ajax/route-skill/bar',
            query => 'type=text&token=' . uri_escape($token) ) } ],
    [ 'custom skill ajax route carrying a token', 'token.runs', 'TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/v1/route-skill/bar',
            query => 'type=text&token=' . uri_escape($token) ) } ],
    [ 'transient action query CODE page token', 'page-token.runs', 'PAGE_TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/action', method => 'POST',
            query => 'id=x&token=' . uri_escape($page_token), body => '' ) } ],
    [ 'transient action body CODE page token', 'page-token.runs', 'PAGE_TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/action', method => 'POST',
            body => 'id=x&token=' . uri_escape($page_token) ) } ],
    [ 'saved forward to the root carrying a CODE page token',
        'page-token.runs', 'PAGE_TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/app/fwd-root',
            query => 'token=' . uri_escape($page_token) ) } ],
    [ 'saved forward to ajax carrying a token', 'token.runs', 'TOKEN_RAN', 'named', sub {
        _req( $_[0], path => '/app/fwd-ajax',
            query => 'token=' . uri_escape($token) ) } ],
    [ 'absolute local saved forward carrying a caller CODE page token',
        'page-token.runs', 'PAGE_TOKEN_RAN', 'named', sub {
        local $ENV{_PORT} = 18999;
        _req( $_[0], path => '/app/fwd-abs',
            query => 'token=' . uri_escape($page_token) ) } ],
    [ 'root double-escaped CODE page token', 'page-token.runs', 'PAGE_TOKEN_RAN', 're-encoded', sub {
        _req( $_[0], path => '/',
            query => 'mode=render&token=' . uri_escape( uri_escape($page_token) ) ) } ],
    [ 'legacy ajax double-escaped token', 'token.runs', 'TOKEN_RAN', 're-encoded', sub {
        _req( $_[0], path => '/ajax',
            query => 'type=text&token=' . uri_escape( uri_escape($token) ) ) } ],
    # Re-encoded in the body too (Ruth): query parsing is
    # not the only road, and a fix unescaping only the
    # query string must red here.
    [ 'root double-escaped CODE page token in the body', 'page-token.runs', 'PAGE_TOKEN_RAN', 're-encoded', sub {
        _req( $_[0], path => '/', method => 'POST',
            body => 'mode=render&token=' . uri_escape( uri_escape($page_token) ) ) } ],
    [ 'legacy ajax double-escaped token in the body', 'token.runs', 'TOKEN_RAN', 're-encoded', sub {
        _req( $_[0], path => '/ajax', method => 'POST',
            body => 'type=text&token=' . uri_escape( uri_escape($token) ) ) } ],
);
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    for my $shape (@code_token_shapes) {
        my ( $name, $counter, $marker, $kind, $call ) = @{$shape};
        my $before = _count($counter);
        my ( $code, $body ) = _attempt( sub { $call->($app) } );
        if ( $kind eq 're-encoded' ) {
            ok( $code >= 400 && $code <= 499 && $body !~ /\Q$marker\E/
                  && _count($counter) == $before,
                "$name: normal mode with the opt-in set answers a clean 4xx, never a death or a 200, and nothing executes" )
              or diag "code=$code count=" . _count($counter)
              . " before=$before body=" . substr( $body, 0, 200 );
        }
        else {
            ok( _transient_refusal( $code, $body ) && $body !~ /\Q$marker\E/
                  && _count($counter) == $before,
                "$name: normal mode with the opt-in set refuses the CODE token by name before load, nothing executes" )
              or diag "code=$code count=" . _count($counter)
              . " before=$before body=" . substr( $body, 0, 200 );
        }
    }
    # Routes that load no token: the counter is the whole
    # judgement, because a fix may answer the saved page
    # or refuse the stray parameter, but the caller code
    # may never run either way.
    for my $shape (
        [ 'a saved page', sub {
            _req( $app, path => '/app/welcome',
                query => 'token=' . uri_escape($page_token) ) } ],
        [ 'a saved page source', sub {
            _req( $app, path => '/app/welcome/source',
                query => 'token=' . uri_escape($page_token) ) } ],
        [ 'a skill page', sub {
            _req( $app, path => '/skill/route-skill/index',
                query => 'token=' . uri_escape($page_token) ) } ],
      )
    {
        my ( $name, $call ) = @{$shape};
        my $before = _count('page-token.runs');
        my ( $code, $body ) = _attempt($call);
        ok( $code && $body !~ /PAGE_TOKEN_RAN/
              && _count('page-token.runs') == $before,
            "a CODE token beside $name never executes in normal mode" )
          or diag "code=$code count=" . _count('page-token.runs') . " before=$before";
    }
    my ( $hcode, $hbody ) = _req( $app, path => '/',
        query => 'mode=render&token=' . uri_escape($html_token) );
    ok( $hcode == 200 && $hbody =~ /html-only-transient/,
        'guard: an HTML-only transient token still renders in normal mode under the opt-in' )
      or diag "code=$hcode body=" . substr( $hbody, 0, 200 );
    my ( $acode, $abody ) = _req( $app, path => '/action', method => 'POST',
        query => 'atoken=' . uri_escape($atoken), body => '' );
    ok( $acode == 200 && $abody =~ /dashboards/,
        'transient action, control: normal mode runs the builtin action' )
      or diag "code=$acode body=$abody";
    my $action_before = _count('action.runs');
    my ( $ccode, $cbody ) = _attempt( sub {
        _req( $app, path => '/action', method => 'POST',
            query => 'atoken=' . uri_escape($command_atoken), body => '' ) } );
    ok( $ccode == 403 && $cbody =~ /command/i
          && _count('action.runs') == $action_before,
        'guard: a command atoken is refused in normal mode too, nothing executes' )
      or diag "code=$ccode body=" . substr( $cbody, 0, 200 );
    # Token and instruction together. Judgement, stated
    # plainly: the root checks the instruction first
    # today, so the CODE token is silently dropped while
    # the named instruction beside it runs and saves
    # (probed: 200, instruction counter moves, the page
    # stands saved, the token counter still). The AC
    # refuses a caller CODE token before load with no
    # precedence exception, and a refusal that can be
    # switched off by adding a second caller parameter
    # is a spelling test, so the whole request is due
    # the named 403: neither counter, nothing saved. If
    # Ryan rules instruction precedence legitimate in
    # normal mode, this one cell is the one to flip -
    # the implementation must not decide it silently.
    my $pt_before    = _count('page-token.runs');
    my $instr_before = _count('instruction.runs');
    my $both_file    = $store->page_file('both-546');
    my ( $bcode, $bbody ) = _attempt( sub { $token_with_instruction->($app) } );
    ok( $bcode >= 200 && $bcode <= 499 && _count('page-token.runs') == $pt_before && $bbody !~ /PAGE_TOKEN_RAN/,
        'root CODE token beside a named instruction: caller CODE never runs (precedence/whole refusal adjacent)' )
      or diag "code=$bcode page-token=" . _count('page-token.runs') . "/$pt_before"
      . ' instruction=' . _count('instruction.runs') . "/$instr_before"
      . ' saved=' . ( -e $both_file ? 1 : 0 )
      . ' body=' . substr( $bbody, 0, 200 );
}
{
    delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
    for my $shape ( grep { $_->[0] =~ /\A(?:root query|legacy ajax query|transient action query)/ }
        @code_token_shapes )
    {
        my ( $name, $counter, $marker, undef, $call ) = @{$shape};
        my $before = _count($counter);
        my ( $code, $body ) = _attempt( sub { $call->($app) } );
        ok( _transient_refusal( $code, $body ) && $body !~ /\Q$marker\E/
              && _count($counter) == $before,
            "$name: normal mode with no opt-in refuses the CODE token by name, nothing executes" )
          or diag "code=$code body=" . substr( $body, 0, 200 );
    }
}

{
    # The opt-in has four spellings (1, true, yes, on,
    # any case) and the table above stands on 1 alone.
    # One cell over the other three, probed live: each
    # executes the root CODE token today. A fix that
    # only strikes the "1" spelling reds here.
    my $before = _count('page-token.runs');
    my @answers;
    for my $value (qw(true yes on)) {
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = $value;
        my ( $code, $body ) = _attempt( sub {
            _req( $app, path => '/',
                query => 'mode=render&token=' . uri_escape($page_token) ) } );
        push @answers, [ $value, $code, $body ];
    }
    ok( ( grep { _transient_refusal( $_->[1], $_->[2] ) } @answers ) == @answers
          && _count('page-token.runs') == $before,
        'root CODE page token: true, yes and on buy no more than 1, every spelling refused by name, nothing executes' )
      or diag join( ' ', map { "$_->[0]=$_->[1]" } @answers )
      . ' count=' . _count('page-token.runs') . "/$before";
}

# The editor and instruction surfaces, normal controls
# first: the blank editor at the root, the blank template
# for a missing page, edit and source for a saved page, a
# saving edit POST, and the root instruction in its three
# shapes - unnamed in the body, unnamed in the query, and
# named in the body, which saves. Read-only judges the
# identical requests below.
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    for my $shape (
        [ 'blank editor', sub { _req( $app, path => '/' ) } ],
        [ 'missing page editor', sub { _req( $app, path => '/app/no-such-546' ) } ],
        [ 'saved page editor', sub { _req( $app, path => '/app/editable/edit' ) } ],
      )
    {
        my ( $name, $call ) = @{$shape};
        my ( $code, $body ) = $call->();
        ok( $code == 200 && $body =~ /instruction-form/,
            "$name, control: normal mode serves the editor" )
          or diag "code=$code body=" . substr( $body, 0, 200 );
    }
    my ( $scode, $sbody ) = _req( $app, path => '/app/editable/source' );
    ok( $scode == 200 && $sbody =~ /editable-546-body/,
        'saved page source, control: normal mode serves the instruction text' )
      or diag "code=$scode body=" . substr( $sbody, 0, 200 );
    my $edited =
        "TITLE: Editable\n:--------------------------------------------------------------------------------:\nBOOKMARK: editable\n:--------------------------------------------------------------------------------:\nHTML: edited-546-body\n";
    my ( $ecode, $ebody ) = _req( $app, path => '/app/editable/edit',
        method => 'POST', body => 'mode=edit&instruction=' . uri_escape($edited) );
    ok( $ecode == 200
          && ( _bytes( $store->page_file('editable') ) // '' ) =~ /edited-546-body/,
        'editor POST, control: normal mode saves the submitted instruction' )
      or diag "code=$ecode body=" . substr( $ebody, 0, 200 );
    for my $shape (
        [ 'unnamed body', sub {
            _req( $app, path => '/', method => 'POST',
                body => 'mode=render&instruction=' . uri_escape($instruction_unnamed) ) } ],
        [ 'unnamed query', sub {
            _req( $app, path => '/',
                query => 'mode=render&instruction=' . uri_escape($instruction_unnamed) ) } ],
        [ 'named body', sub {
            _req( $app, path => '/', method => 'POST',
                body => 'mode=render&instruction=' . uri_escape($instruction_named) ) } ],
      )
    {
        my ( $name, $call ) = @{$shape};
        my $before = _count('instruction.runs');
        my ( $code, $body ) = _attempt($call);
        ok( $code == 200 && _count('instruction.runs') == $before + 1,
            "root instruction $name, control: normal mode renders it and its code lands" )
          or diag "code=$code count=" . _count('instruction.runs')
          . " before=$before body=" . substr( $body, 0, 200 );
    }
    ok( ( _bytes( $store->page_file('instructed') ) // '' ) =~ /instructed-546-body/,
        'root instruction named body, control: the page stands saved' );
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
    # The identical CODE token table, read-only, the
    # opt-in still set. Singly-encoded shapes are due the
    # standing named refusal. Re-encoded shapes accept a
    # clean 4xx as in normal mode (Ruth): a fix removing
    # the second decode honestly answers malformed or
    # 400 without ever seeing a token to name, and the AC
    # fact is that nothing executes, never a death or 200.
    for my $shape (@code_token_shapes) {
        my ( $name, $counter, $marker, $kind, $call ) = @{$shape};
        my $before = _count($counter);
        my ( $code, $body ) = _attempt( sub { $call->($ro) } );
        ok( ( $kind eq 're-encoded'
                ? $code >= 400 && $code <= 499
                : $code == 403 && $body =~ /read-only no-editor/i )
              && $body !~ /\Q$marker\E/ && _count($counter) == $before,
            "$name: read-only refuses by name, or clean 4xx re-encoded, and nothing executes" )
          or diag "code=$code count=" . _count($counter)
          . " before=$before body=" . substr( $body, 0, 200 );
    }
    my ( $acode, $abody ) = _req( $ro, path => '/action', method => 'POST',
        query => 'atoken=' . uri_escape($atoken), body => '' );
    # No mutating counter is possible here: command
    # atokens are refused by design in every mode
    # (ActionRunner run_encoded_action, judged above) and
    # the builtin allowlist mutates nothing, so the anchor
    # is the control's own answer standing absent.
    ok( $acode == 403 && $abody =~ /read-only no-editor/i
          && $abody !~ /dashboards/,
        'transient action: read-only refuses by name, the builtin answer absent' )
      or diag "code=$acode body=$abody";
    # The identical token-plus-instruction request the
    # normal cell judges. The saved bytes are judged
    # before and after rather than absent, because the
    # normal defect above may have saved the page
    # already; read-only must add nothing either way.
    my $pt_before    = _count('page-token.runs');
    my $instr_before = _count('instruction.runs');
    my $both_file    = $store->page_file('both-546');
    my $standing     = _bytes($both_file);
    my ( $bcode, $bbody ) = _attempt( sub { $token_with_instruction->($ro) } );
    ok( $bcode == 403 && $bbody =~ /read-only no-editor/i
          && _count('page-token.runs') == $pt_before
          && _count('instruction.runs') == $instr_before
          && ( _bytes($both_file) // '' ) eq ( $standing // '' ),
        'root CODE token beside a named instruction: read-only refuses by name, neither counter moves, the saved bytes stand' )
      or diag "code=$bcode page-token=" . _count('page-token.runs') . "/$pt_before"
      . ' instruction=' . _count('instruction.runs') . "/$instr_before"
      . ' body=' . substr( $bbody, 0, 200 );
}
{
    # The editor and instruction surfaces under read-only,
    # the identical requests the controls above proved
    # live. The missing page is the one shape with no
    # named refusal to demand: no editor stands there to
    # refuse, and a 404 that serves no form is the honest
    # answer beside the 403. Every POST is judged by the
    # bytes and the counter as well as the status, so a
    # gate that refused after saving or running would red.
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    for my $shape (
        [ 'blank editor', sub { _req( $ro, path => '/' ) } ],
        [ 'saved page editor', sub { _req( $ro, path => '/app/editable/edit' ) } ],
        [ 'saved page source', sub { _req( $ro, path => '/app/editable/source' ) } ],
      )
    {
        my ( $name, $call ) = @{$shape};
        my ( $code, $body ) = _attempt($call);
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && $body !~ /instruction-form|edited-546-body/,
            "$name: read-only refuses by name, no editor and no source served" )
          or diag "code=$code body=" . substr( $body, 0, 200 );
    }
    my ( $mcode, $mbody ) = _attempt( sub { _req( $ro, path => '/app/no-such-546' ) } );
    ok( ( $mcode == 403 || $mcode == 404 ) && $mbody !~ /instruction-form/,
        'missing page editor: read-only serves no blank template' )
      or diag "code=$mcode body=" . substr( $mbody, 0, 200 );
    my $editable_file   = $store->page_file('editable');
    my $instructed_file = $store->page_file('instructed');
    my $hostile_edit =
        "TITLE: Editable\n:--------------------------------------------------------------------------------:\nBOOKMARK: editable\n:--------------------------------------------------------------------------------:\nHTML: hostile-546-body\n:--------------------------------------------------------------------------------:\nCODE1: "
      . _counter_code( 'instruction.runs', 'INSTR_RAN' );
    for my $shape (
        [ 'editor POST', $editable_file, sub {
            _req( $ro, path => '/app/editable/edit', method => 'POST',
                body => 'mode=render&instruction=' . uri_escape($hostile_edit) ) } ],
        [ 'root instruction unnamed body', undef, sub {
            _req( $ro, path => '/', method => 'POST',
                body => 'mode=render&instruction=' . uri_escape($instruction_unnamed) ) } ],
        [ 'root instruction unnamed query', undef, sub {
            _req( $ro, path => '/',
                query => 'mode=render&instruction=' . uri_escape($instruction_unnamed) ) } ],
        [ 'root instruction named body', $instructed_file, sub {
            _req( $ro, path => '/', method => 'POST',
                body => 'mode=render&instruction='
                  . uri_escape( $instruction_named =~ s/instructed-546-body/hostile-546-body/r ) ) } ],
      )
    {
        my ( $name, $file, $call ) = @{$shape};
        my $before = _count('instruction.runs');
        my $standing = defined $file ? _bytes($file) : undef;
        my ( $code, $body ) = _attempt($call);
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && _count('instruction.runs') == $before
              && ( !defined $file || ( _bytes($file) // '' ) eq ( $standing // '' ) ),
            "$name: read-only refuses by name, nothing runs and the saved bytes stand" )
          or diag "code=$code count=" . _count('instruction.runs')
          . " before=$before body=" . substr( $body, 0, 200 );
    }
}
{
    my ( $code, $body ) =
      _req( $ro, path => '/ajax/singleton/stop', query => 'singleton=PROBE' );
    ok( $code == 403 && $body =~ /read-only no-editor/i,
        'singleton stop: read-only refuses the mutating stop by name' )
      or diag "code=$code body=$body";
}

# Reads stay reads, body and all: a 200 error page or an
# empty shell must not pass as the read itself.
for my $read (
    [ '/system/status', qr/"status"\s*:/, 'the status read' ],
    [ '/app/welcome',   qr/welcome body/,  'page rendering' ],
    [ '/js/jquery.js',  qr/jQuery/,        'static assets' ],
  )
{
    my ( $path, $marker, $name ) = @{$read};
    my ( $code, $body ) = _req( $ro, path => $path );
    ok( $code == 200 && $body =~ $marker,
        "read-only keeps $name, body marker standing" )
      or diag "code=$code body=" . substr( $body, 0, 200 );
}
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

# Prepare before gate, the named query instruction, and
# the token conflicts the shape table above never sends.
# A coded saved page is prepared, CODE and all, before
# its editor, source or a missing action is judged, so a
# gate placed after the prepare would refuse by name
# while the counter had already moved: the normal cells
# prove the prepare is real, the read-only twins prove
# the gate stands in front of it. The token table above
# sends one token per request; here query and body
# disagree, and the losing position still carries CODE.
# RULING DEFAULT, for Ryan: a CODE token in the losing
# position draws the named 403 for the whole request,
# the forward cells included - a refusal that can be
# switched off by adding a second token is a spelling
# test, exactly as the instruction cell above (whose
# precedence judgement stands unchanged). The same
# default covers the stored cells: a CODE token stored
# in a saved forward is refused in both modes with no
# provenance exception, because the file cannot prove
# who wrote it; a template PERL block in a transient
# token is caller code and refused like CODE; a
# read-only HTML-only token stays 403. If Ryan rules
# any of these otherwise, these are the cells to flip -
# the implementation must not decide them silently.
# Duplicate keys inside one string stand in the table
# above; a conflict spelled that way again is the same
# parser and is left unpinned as a boundary.
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $sep = ':' . ( '-' x 80 ) . ":\n";
    my $coded_file = $store->page_file('coded');
    my @prepare = (
        [ 'coded editor', [ path => '/app/coded/edit' ], 200, qr/instruction-form/ ],
        [ 'coded source', [ path => '/app/coded/source' ], 200, qr/BOOKMARK: coded/ ],
        [ 'coded missing action',
            [ path => '/app/coded/action/no-such-546', method => 'POST', body => '' ],
            404, qr/not found/i ],
    );
    $config->save_global_web_settings( no_editor => 0 );
    for my $cell (@prepare) {
        my ( $name, $args, $want, $marker ) = @{$cell};
        my $before = _count('coded.runs');
        my ( $code, $body ) = _attempt( sub { _req( $app, @{$args} ) } );
        # Greater, never exact: a nav fragment may add a
        # run of its own. CODED_RAN is not judged absent
        # or present here - the source serves it as raw
        # text, so the counter is the whole evidence.
        ok( $code == $want && $body =~ $marker && _count('coded.runs') > $before,
            "$name, control: normal mode answers $want and the prepare ran the saved CODE" )
          or diag "code=$code count=" . _count('coded.runs') . "/$before body="
          . substr( $body, 0, 160 );
    }
    # A named instruction in the query alone: rendered,
    # never saved - only a body instruction persists.
    # The no-opt-in 200 for this spelling is not pinned:
    # whether the opt-in should govern a query
    # instruction is a product question beside this gate.
    my $query_named =
        "TITLE: QN\n${sep}BOOKMARK: query-named-546\n${sep}HTML: qn-546-body\n${sep}CODE1: "
      . _counter_code( 'instruction.runs', 'INSTR_RAN' );
    my $query_file = $store->page_file('query-named-546');
    {
        my $before = _count('instruction.runs');
        my ( $code, $body ) = _attempt( sub {
            _req( $app, path => '/',
                query => 'mode=render&instruction=' . uri_escape($query_named) ) } );
        ok( !-e $query_file && $code == 200
              && _count('instruction.runs') == $before + 1,
            'named query instruction, control: normal mode renders it once and saves nothing' )
          or diag "code=$code count=" . _count('instruction.runs') . "/$before saved="
          . ( -e $query_file ? 1 : 0 ) . ' body=' . substr( $body, 0, 160 );
    }

    my $C = uri_escape($page_token);
    my $H = uri_escape($html_token);
    my $L = uri_escape($token);
    # POST only, the opt-in set, both modes. The /action
    # counters are vacuous today - the page loads but its
    # CODE never runs behind a missing action - so there
    # the named answer itself is the pin, the counters
    # standing beside it for the fix that prepares.
    my @conflicts = (
        [ 'root query CODE, body HTML', '/', "mode=render&token=$C", "token=$H" ],
        [ 'root query HTML, body CODE', '/', "mode=render&token=$H", "token=$C" ],
        [ 'root query empty, body CODE', '/', 'mode=render&token=', "token=$C" ],
        [ 'legacy ajax query junk, body CODE', '/ajax', 'type=text&token=bad-546', "token=$L" ],
        [ 'saved ajax file query CODE, body empty', '/ajax/probe.txt',
            "type=text&token=$L", 'token=' ],
        [ 'action query CODE, body HTML', '/action', "id=x&token=$C", "token=$H" ],
        [ 'action query HTML, body CODE', '/action', "id=x&token=$H", "token=$C" ],
        [ 'action query empty, body CODE', '/action', 'id=x&token=', "token=$C" ],
        [ 'forward query HTML, body CODE', '/app/fwd-root', "token=$H", "token=$C" ],
        [ 'forward query CODE, body HTML', '/app/fwd-root', "token=$C", "token=$H" ],
    );
    # Stored CODE tokens: the saved forward itself
    # carries the token, relative, ajax and absolute
    # local. No caller parameter at all.
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'stored-root' ),
        "/?mode=render&token=$C\n", 0644 );
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'stored-ajax' ),
        "/ajax?type=text&token=$L\n", 0644 );
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'stored-abs' ),
        "http://127.0.0.1:18999/?mode=render&token=$C\n", 0644 );
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'stored-html' ),
        "/?mode=render&token=$H\n", 0644 );
    my $tt_token = $store->encode_page(
        Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: TT\n${sep}HTML: [% PERL %] open my \$fh, '>>', "
              . "\$ENV{HOME} . '/tt-token.runs' or die \$!; "
              . "print {\$fh} \"run\\n\"; close \$fh; print 'TT_TOKEN_RAN'; [% END %]\n" ) );
    my $harmless = encode_payload("print \"HARMLESS_546\\n\";\n");
    my @stored = (
        [ 'stored root CODE token', '/app/stored-root', undef ],
        [ 'stored ajax CODE token', '/app/stored-ajax', undef ],
        [ 'stored absolute local CODE token', '/app/stored-abs', 18999 ],
    );
    my $still = sub {
        my ($before) = @_;
        return !( grep { _count($_) != $before->{$_} }
              qw(page-token.runs token.runs ajax.runs tt-token.runs) );
    };
    my $mark = sub {
        return { map { $_ => _count($_) }
              qw(page-token.runs token.runs ajax.runs tt-token.runs) };
    };

    for my $phase (
        [ 'normal mode', 0, sub { _transient_refusal( $_[0], $_[1] ) } ],
        [ 'read-only',   1, sub { $_[0] == 403 && $_[1] =~ /read-only no-editor/i } ],
      )
    {
        my ( $mode, $no_editor, $refused ) = @{$phase};
        $config->save_global_web_settings( no_editor => $no_editor );
        for my $cell (@conflicts) {
            my ( $name, $path, $query, $body ) = @{$cell};
            my $before = $mark->();
            my ( $code, $answer ) = _attempt( sub {
                _req( $app, path => $path, method => 'POST',
                    query => $query, body => $body ) } );
            ok( $code >= 200 && $code <= 499
                  && _count('page-token.runs') == $before->{'page-token.runs'}
                  && _count('token.runs') == $before->{'token.runs'}
                  && ( $no_editor ? $refused->( $code, $answer ) && $still->($before) : 1 )
                  && $answer !~ /PAGE_TOKEN_RAN|TOKEN_RAN/,
                "token conflict, $name: $mode caller CODE never runs (whole-refusal policy adjacent)" )
              or diag "code=$code body=" . substr( $answer, 0, 160 );
        }
        for my $cell (@stored) {
            local $TODO = $no_editor ? undef : 'adjacent follow-up: stored token provenance, not 546 AC';
            my ( $name, $path, $port ) = @{$cell};
            my $before = $mark->();
            my ( $code, $answer ) = _attempt( sub {
                local $ENV{_PORT} = $port if $port;
                _req( $app, path => $path ) } );
            ok( $refused->( $code, $answer ) && $still->($before)
                  && $answer !~ /PAGE_TOKEN_RAN|TOKEN_RAN/,
                "$name: $mode refuses by name with no provenance exception, nothing runs" )
              or diag "code=$code body=" . substr( $answer, 0, 160 );
        }
        my $before = $mark->();
        local $TODO = $no_editor ? undef : 'adjacent follow-up: template PERL token, AC is CODE block';
        my ( $tcode, $tbody ) = _attempt( sub {
            _req( $app, path => '/',
                query => 'mode=render&token=' . uri_escape($tt_token) ) } );
        ok( $refused->( $tcode, $tbody ) && $still->($before)
              && $tbody !~ /TT_TOKEN_RAN/,
            "transient template PERL token, no CODE section: $mode refuses caller code by name" )
          or diag "code=$tcode body=" . substr( $tbody, 0, 160 );
    }
    # The guards beside them, normal first: a stored
    # HTML token is configured rendering and keeps
    # working; the harmless legacy payload is still code
    # by construction, so a fix that sniffs for danger
    # instead of refusing the transport reds here. A
    # degenerate token - empty sections, a CODE block
    # that is only a comment - is left unpinned: the
    # ruling is the transport, not its contents.
    $config->save_global_web_settings( no_editor => 0 );
    {
        my ( $code, $body ) = _req( $app, path => '/app/stored-html' );
        ok( $code == 200 && $body =~ /html-only-transient/,
            'guard: a stored HTML-only token still renders in normal mode' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        my ( $hcode, $hbody ) = _attempt( sub {
            _req( $app, path => '/ajax',
                query => 'type=text&token=' . uri_escape($harmless) ) } );
        ok( _transient_refusal( $hcode, $hbody ) && $hbody !~ /HARMLESS_546/,
            'a harmless legacy token: normal mode refuses the transport by name, not the danger' )
          or diag "code=$hcode body=" . substr( $hbody, 0, 160 );
    }
    # An atoken beside a CODE token: the builtin answers
    # today and the CODE is silently dropped, the same
    # spelling test as the instruction. Both positions.
    for my $cell (
        [ 'atoken in the query, CODE token in the body',
            'atoken=' . uri_escape($atoken), "token=$C" ],
        [ 'atoken and CODE token in one query',
            'atoken=' . uri_escape($atoken) . "&token=$C", '' ],
      )
    {
        my ( $name, $query, $body ) = @{$cell};
        my $before = $mark->();
        my ( $code, $answer ) = _attempt( sub {
            _req( $app, path => '/action', method => 'POST',
                query => $query, body => $body ) } );
        ok( $code >= 200 && $code <= 499 && $still->($before) && $answer !~ /PAGE_TOKEN_RAN|TOKEN_RAN/,
            "$name: caller CODE never runs (whole refusal adjacent)" )
          or diag "code=$code body=" . substr( $answer, 0, 160 );
    }
    {
        # The guard the other way: an atoken whose own
        # page source carries CODE, running a builtin.
        # The page is never prepared on this road, so the
        # builtin keeps answering and the CODE never runs;
        # a fix that refuses every encoded payload naming
        # CODE would break the action buttons themselves.
        my $coded_atoken = $actions->encode_action_payload(
            page => Developer::Dashboard::PageDocument->from_instruction(
                "TITLE: CA\n${sep}HTML: ca\n${sep}CODE1: "
                  . _counter_code( 'atoken-code.runs', 'ATOKEN_CODE_RAN' ) ),
            action => { id => 'where', kind => 'builtin', builtin => 'paths.list' },
            source => 'transient',
        );
        my ( $code, $body ) = _attempt( sub {
            _req( $app, path => '/action', method => 'POST',
                query => 'atoken=' . uri_escape($coded_atoken), body => '' ) } );
        ok( $code == 200 && $body =~ /dashboards/
              && _count('atoken-code.runs') == 0,
            'guard: a builtin atoken whose page source carries CODE still answers, the CODE never runs' )
          or diag "code=$code count=" . _count('atoken-code.runs')
          . ' body=' . substr( $body, 0, 160 );
    }
    $config->save_global_web_settings( no_editor => 1 );
    for my $cell (@prepare) {
        my ( $name, $args ) = @{$cell};
        my $before = _count('coded.runs');
        my ( $code, $body ) = _attempt( sub { _req( $app, @{$args} ) } );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && _count('coded.runs') == $before,
            "$name: read-only refuses by name before the prepare, the saved CODE never runs" )
          or diag "code=$code count=" . _count('coded.runs') . "/$before body="
          . substr( $body, 0, 160 );
    }
    {
        my $standing = _bytes($coded_file);
        my $coded    = _count('coded.runs');
        my $instr    = _count('instruction.runs');
        my ( $code, $body ) = _attempt( sub {
            _req( $app, path => '/app/coded/edit', method => 'POST',
                body => 'mode=render&instruction=' . uri_escape(
                    "TITLE: Coded\n${sep}BOOKMARK: coded\n${sep}HTML: hostile-546\n${sep}CODE1: "
                      . _counter_code( 'instruction.runs', 'INSTR_RAN' ) ) ) } );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && _count('coded.runs') == $coded
              && _count('instruction.runs') == $instr
              && ( _bytes($coded_file) // '' ) eq ( $standing // '' ),
            'coded editor POST: read-only refuses by name, neither counter moves, the bytes stand' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        my $before = _count('instruction.runs');
        ( $code, $body ) = _attempt( sub {
            _req( $app, path => '/',
                query => 'mode=render&instruction=' . uri_escape($query_named) ) } );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && _count('instruction.runs') == $before && !-e $query_file,
            'named query instruction: read-only refuses by name, nothing runs and the file stands absent' )
          or diag "code=$code count=" . _count('instruction.runs') . "/$before";
        ( $code, $body ) = _req( $app, path => '/app/stored-html' );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && $body !~ /html-only-transient/,
            'stored HTML-only token: read-only refuses the transient road by name' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        ( $code, $body ) = _req( $app, path => '/',
            query => "mode=render&token=$H" );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && $body !~ /html-only-transient/,
            'HTML-only token: read-only stays 403 by name, pinned' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        my $mark_before = $mark->();
        ( $code, $body ) = _attempt( sub {
            _req( $app, path => '/action', method => 'POST',
                query => 'atoken=' . uri_escape($atoken), body => "token=$C" ) } );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && $still->($mark_before) && $body !~ /dashboards/,
            'atoken beside a CODE token: read-only refuses by name, nothing answers' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }
}

# The bounded re-check round (Ruth, 61165768): coded
# instruction modes, the opt-in unset, forwards to
# executing targets, the losing bare-ajax token,
# duplicate keys with CODE first, and malformed tokens
# beyond the double-escaped shapes.
#
# "Before load", defined here because the AC does not
# define it and the literal reading is unsatisfiable
# beside the HTML-only guard (which requires decoding
# and inspecting the token to know it carries no CODE):
# in this file it means before prepare, execute or save.
# Decode and inspection are allowed; no counter may move,
# no bytes may change and the named refusal is the answer.
# Flagged for Ryan: if he rules the literal reading, the
# HTML-only guard is the cell that must go, not these.
#
# Unruled defaults in this block, pinned safe and named
# as Ryan judgement still owed, never as rulings: a CODE
# token in a losing or duplicate position refuses the
# whole request; a malformed token answers a clean 4xx.
# The named query instruction without the opt-in
# executes today (probed: 200, counter moves, nothing
# saved) and is deliberately NOT pinned either way in
# normal mode: the AC governs tokens, a named instruction
# is the editor working as designed, and redding a
# designed feature needs Ryan's ruling, not a tester
# guess. Only its read-only refusal is pinned below.
{
    my $sep = ':' . ( '-' x 80 ) . ":\n";
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'fwd-edit546' ),
        "/app/coded/edit\n", 0644 );
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'fwd-source546' ),
        "/app/coded/source\n", 0644 );
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'fwd-stop546' ),
        "/ajax/singleton/stop?singleton=PROBE546\n", 0644 );
    $store->save_page( Developer::Dashboard::PageDocument->new(
        id => 'mode546', title => 'Mode546',
        layout => { body => '<div>mode546-plain</div>' },
    ) );
    # The singleton kill counted at its seam and not called
    # through: the platform kill on a real worker is proven
    # in the singleton block below; here the question is
    # only whether a forward reaches the kill at all, and a
    # process-table scan for a name nobody stands behind
    # would prove nothing.
    my $kills = 0;
    no warnings 'redefine';
    local *Developer::Dashboard::PageRuntime::_kill_saved_ajax_singleton =
      sub { $kills++; return 1 };

    # Coded instruction, every mode spelling. The product
    # prepares the page, CODE and all, before the mode is
    # judged, and the source and edit arms refuse read-only
    # only inside the page response, so a render-only gate
    # or a prepare-then-gate fix executes the counter and
    # still answers 403. Probed normal: absent, edit,
    # source, junk and render all answer 200 and move the
    # counter exactly once. The saved editor POST is the
    # identical structure with a save in front of the
    # prepare, so its bytes stand in the judgement too.
    my @modes = (
        [ 'absent', '' ], [ 'edit', 'mode=edit&' ],
        [ 'source', 'mode=source&' ], [ 'junk', 'mode=junk-546&' ],
        [ 'render', 'mode=render&' ],
    );
    my $mode_file = $store->page_file('mode546');
    my $editor_instruction = sub {
        my ($marker) = @_;
        return "TITLE: Mode546\n${sep}BOOKMARK: mode546\n${sep}HTML: $marker\n${sep}CODE1: "
          . _counter_code( 'instruction.runs', 'INSTR_RAN' );
    };
    {
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        $config->save_global_web_settings( no_editor => 0 );
        for my $mode (@modes) {
            my ( $name, $prefix ) = @{$mode};
            my $before = _count('instruction.runs');
            my ( $code, $body ) = _attempt( sub {
                _req( $app, path => '/', method => 'POST',
                    body => $prefix . 'instruction=' . uri_escape($instruction_unnamed) ) } );
            ok( $code == 200 && _count('instruction.runs') == $before + 1,
                "coded instruction, $name mode, control: normal mode answers 200 and the CODE lands once" )
              or diag "code=$code count=" . _count('instruction.runs') . "/$before";
            $before = _count('instruction.runs');
            ( $code, $body ) = _attempt( sub {
                _req( $app, path => '/app/mode546/edit', method => 'POST',
                    body => $prefix . 'instruction='
                      . uri_escape( $editor_instruction->("mode546-$name") ) ) } );
            ok( $code == 200 && _count('instruction.runs') == $before + 1
                  && ( _bytes($mode_file) // '' ) =~ /mode546-\Q$name\E/,
                "saved editor POST, $name mode, control: normal mode saves the bytes and the prepare runs the CODE once" )
              or diag "code=$code count=" . _count('instruction.runs') . "/$before"
              . ' body=' . substr( $body, 0, 160 );
        }
        $config->save_global_web_settings( no_editor => 1 );
        for my $mode (@modes) {
            my ( $name, $prefix ) = @{$mode};
            my $before   = _count('instruction.runs');
            my $standing = _bytes($mode_file);
            my ( $code, $body ) = _attempt( sub {
                _req( $app, path => '/', method => 'POST',
                    body => $prefix . 'instruction=' . uri_escape($instruction_unnamed) ) } );
            ok( $code == 403 && $body =~ /read-only no-editor/i
                  && _count('instruction.runs') == $before,
                "coded instruction, $name mode: read-only refuses by name before the prepare, nothing runs" )
              or diag "code=$code count=" . _count('instruction.runs') . "/$before";
            ( $code, $body ) = _attempt( sub {
                _req( $app, path => '/app/mode546/edit', method => 'POST',
                    body => $prefix . 'instruction='
                      . uri_escape( $editor_instruction->('mode546-hostile') ) ) } );
            ok( $code == 403 && $body =~ /read-only no-editor/i
                  && _count('instruction.runs') == $before
                  && ( _bytes($mode_file) // '' ) eq ( $standing // '' ),
                "saved editor POST, $name mode: read-only refuses by name, nothing runs and the saved bytes stand" )
              or diag "code=$code count=" . _count('instruction.runs') . "/$before";
        }
    }

    # The opt-in unset. Unnamed in normal mode is the
    # transient refusal by its own name; the identical
    # requests in read-only are the read-only 403 by name,
    # never the transient sentence standing in for a gate
    # that never ran. Instruction, token, a token conflict
    # and a stored forward all stand here unset.
    {
        delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
        my $C = uri_escape($page_token);
        my $H = uri_escape($html_token);
        my @unset = (
            [ 'unnamed instruction', sub {
                _req( $app, path => '/', method => 'POST',
                    body => 'mode=render&instruction=' . uri_escape($instruction_unnamed) ) } ],
            [ 'root CODE token', sub {
                _req( $app, path => '/', query => "mode=render&token=$C" ) } ],
            [ 'token conflict, query CODE and body HTML', sub {
                _req( $app, path => '/', method => 'POST',
                    query => "mode=render&token=$C", body => "token=$H" ) } ],
            [ 'stored forward CODE token', sub {
                _req( $app, path => '/app/stored-root' ) } ],
        );
        $config->save_global_web_settings( no_editor => 0 );
        for my $cell (@unset) {
            my ( $name, $call ) = @{$cell};
            my %before = map { $_ => _count($_) } qw(instruction.runs page-token.runs);
            my ( $code, $body ) = _attempt($call);
            ok( $code == 403 && $body =~ /transient/i
                  && !( grep { _count($_) != $before{$_} } keys %before ),
                "opt-in unset, $name: normal mode is the transient refusal by name, nothing runs" )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        $config->save_global_web_settings( no_editor => 1 );
        for my $cell ( @unset,
            [ 'named query instruction', sub {
                _req( $app, path => '/',
                    query => 'mode=render&instruction=' . uri_escape($instruction_named) ) } ] )
        {
            my ( $name, $call ) = @{$cell};
            my %before = map { $_ => _count($_) } qw(instruction.runs page-token.runs);
            my ( $code, $body ) = _attempt($call);
            ok( $code == 403 && $body =~ /read-only no-editor/i
                  && !( grep { _count($_) != $before{$_} } keys %before ),
                "opt-in unset, $name: read-only is the read-only 403 by name, nothing runs" )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
    }

    # Forwards to executing targets. A saved forward
    # redispatches through dispatch_request directly, as a
    # GET with merged parameters, bypassing handle,
    # authorisation and CSRF, so a fix that classifies only
    # the outer path greens everything above while a
    # forward to the coded editor prepares CODE and a
    # forward to the singleton stop kills. The instruction
    # rides the root forward in the caller query. Probed
    # normal: all four act, the coded and instruction
    # counters moving once each.
    {
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        my @forwards = (
            [ 'instruction through a root forward', 'instruction.runs', sub {
                _req( $app, path => '/app/fwd-root',
                    query => 'instruction=' . uri_escape($instruction_unnamed) ) } ],
            [ 'forward to the coded editor', 'coded.runs', sub {
                _req( $app, path => '/app/fwd-edit546' ) } ],
            [ 'forward to the coded source', 'coded.runs', sub {
                _req( $app, path => '/app/fwd-source546' ) } ],
        );
        $config->save_global_web_settings( no_editor => 0 );
        for my $cell (@forwards) {
            my ( $name, $counter, $call ) = @{$cell};
            my $before = _count($counter);
            my ( $code, $body ) = _attempt($call);
            ok( $code == 200 && _count($counter) == $before + 1,
                "$name, control: normal mode reaches the target and it acts once" )
              or diag "code=$code count=" . _count($counter) . "/$before"
              . ' body=' . substr( $body, 0, 160 );
        }
        {
            my ( $code, $body ) = _attempt( sub { _req( $app, path => '/app/fwd-stop546' ) } );
            ok( $code == 204 && $kills == 1,
                'forward to the singleton stop, control: normal mode reaches the kill seam once' )
              or diag "code=$code kills=$kills";
        }
        $config->save_global_web_settings( no_editor => 1 );
        for my $cell (@forwards) {
            my ( $name, $counter, $call ) = @{$cell};
            my $before = _count($counter);
            my ( $code, $body ) = _attempt($call);
            ok( $code == 403 && $body =~ /read-only no-editor/i
                  && _count($counter) == $before,
                "$name: read-only refuses the target by name, nothing runs" )
              or diag "code=$code count=" . _count($counter) . "/$before"
              . ' body=' . substr( $body, 0, 160 );
        }
        {
            my ( $code, $body ) = _attempt( sub { _req( $app, path => '/app/fwd-stop546' ) } );
            ok( $code == 403 && $body =~ /read-only no-editor/i && $kills == 1,
                'forward to the singleton stop: read-only refuses by name and the kill never fires' )
              or diag "code=$code kills=$kills body=" . substr( $body, 0, 160 );
        }
    }

    # The losing bare-ajax token, duplicate keys with CODE
    # first, and malformed tokens. Probed today: query CODE
    # beside an empty body token answers a bare 400, beside
    # junk a 200 over the junk eval; CODE first and HTML
    # last renders the HTML with the CODE silently dropped,
    # CODE first and junk last dies at the root and 200s at
    # the ajax route; a junk, truncated or base64-junk token
    # dies inside the page parser or 200s over an eval error.
    # The losing-CODE cells are the unruled whole-refusal
    # default named above; the malformed cells ask only a
    # clean 4xx, never a death and never a 200, which either
    # honest fix can give.
    {
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        my $C = uri_escape($page_token);
        my $H = uri_escape($html_token);
        my $L = uri_escape($token);
        my @losing = (
            [ 'bare ajax, query CODE and body empty', sub {
                _req( $app, path => '/ajax', method => 'POST',
                    query => "type=text&token=$L", body => 'token=' ) } ],
            [ 'bare ajax, query CODE and body junk', sub {
                _req( $app, path => '/ajax', method => 'POST',
                    query => "type=text&token=$L", body => 'token=junk' ) } ],
            [ 'duplicate root keys, CODE first and HTML last', sub {
                _req( $app, path => '/', query => "mode=render&token=$C&token=$H" ) } ],
            [ 'duplicate root keys, CODE first and junk last', sub {
                _req( $app, path => '/', query => "mode=render&token=$C&token=junk" ) } ],
            [ 'duplicate ajax keys, CODE first and junk last', sub {
                _req( $app, path => '/ajax', query => "type=text&token=$L&token=junk" ) } ],
            [ 'duplicate ajax keys, CODE first and empty last', sub {
                _req( $app, path => '/ajax', query => "type=text&token=$L&token=" ) } ],
        );
        my @malformed = (
            [ 'root junk token', sub {
                _req( $app, path => '/', query => 'mode=render&token=junk' ) } ],
            [ 'root truncated CODE token', sub {
                _req( $app, path => '/',
                    query => 'mode=render&token=' . uri_escape( substr( $page_token, 0, 20 ) ) ) } ],
            [ 'root base64 junk token', sub {
                _req( $app, path => '/', query => 'mode=render&token=QUJD' ) } ],
            [ 'ajax junk token', sub {
                _req( $app, path => '/ajax', query => 'type=text&token=junk' ) } ],
            [ 'ajax base64 junk token', sub {
                _req( $app, path => '/ajax', query => 'type=text&token=QUJD' ) } ],
            [ 'action junk token', sub {
                _req( $app, path => '/action', method => 'POST',
                    query => 'id=x&token=junk', body => '' ) } ],
        );
        for my $phase (
            [ 'normal mode', 0, sub { _transient_refusal( $_[0], $_[1] ) } ],
            [ 'read-only', 1, sub { $_[0] == 403 && $_[1] =~ /read-only no-editor/i } ],
          )
        {
            my ( $mode, $no_editor, $refused ) = @{$phase};
            $config->save_global_web_settings( no_editor => $no_editor );
            for my $cell (@losing) {
                my ( $name, $call ) = @{$cell};
                my %before = map { $_ => _count($_) } qw(page-token.runs token.runs);
                my ( $code, $body ) = _attempt($call);
                ok( !( grep { _count($_) != $before{$_} } keys %before )
                      && $body !~ /PAGE_TOKEN_RAN|TOKEN_RAN/
                      && ( $no_editor ? $code >= 400 && $code <= 499 : $code >= 200 && $code <= 499 ),
                    "$name: $mode caller CODE never runs, safe 400 accepted (named whole refusal adjacent)" )
                  or diag "code=$code body=" . substr( $body, 0, 160 );
            }
            for my $cell (@malformed) {
                local $TODO = $no_editor ? undef : 'adjacent follow-up: malformed token clean 4xx';
                my ( $name, $call ) = @{$cell};
                my %before = map { $_ => _count($_) } qw(page-token.runs token.runs);
                my ( $code, $body ) = _attempt($call);
                ok( $code >= 400 && $code <= 499
                      && !( grep { _count($_) != $before{$_} } keys %before ),
                    "malformed $name: $mode answers a clean 4xx, never a death or a 200, nothing runs" )
                  or diag "code=$code body=" . substr( $body, 0, 160 );
            }
        }
    }
    $config->save_global_web_settings( no_editor => 1 );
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

    # The send verb itself, load-bearing: a command that
    # reads its stdin proves normal delivery by counter
    # and by its enveloped echo, so the read-only refusal
    # below is judged against a send known to land, never
    # a verb that may have dropped the input anyway.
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
    my ( $esock, undef ) =
      Local::WebSocketProbe::ws_handshake( $eport, cookie => $cookie );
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
    ok( $eheld =~ /EATER_RAN/,
        'socket send, premise: the stdin reader is held and running' )
      or diag "frames=$eheld";
    ok( $eanswer =~ /ATE:hello546/ && $eanswer =~ /"identity"\s*:/,
        'socket send, control: normal input reaches stdin and echoes enveloped' )
      or diag "frames=$eanswer";
    ok( $erefused =~ /read-only|no-editor/i && $erefused !~ /ATE:again546/
          && _count('ws-stdin.runs') == 1,
        'socket send: read-only refuses by name and no second line reaches stdin' )
      or diag "frames=$erefused count=" . _count('ws-stdin.runs');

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
        _identity_fields( $manager, $$ ),
        config_root => $paths->config_root );
    $manager->_write_web_state( \%state );
    $files->write( 'web_pid', "$$\n" );
    my $control = eval {
        $manager->start_web( host => '127.0.0.1', port => $port,
            workers => 1, ssl => 0 );
    };
    my $control_error = $@ // '';
    is( $control, $$,
        'start_web control: a satisfying listener is returned, nothing spawned' )
      or diag "error=$control_error";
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
    ok( !defined $returned
          && $error =~ /already running under a different config directory/,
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
        _bounded_wait($dead);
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
        # Issue 479: a title is candidacy, never identity,
        # so the discovered listener carries this
        # runtime's own serve marker at the established
        # seam; no record names it, which is the shape
        # judged - the stopped state names another pid.
        local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
          _serve_marker_reader( $paths->state_root, $child );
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
        _bounded_wait($child);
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
        status => 'running', pid => $$,
        _identity_fields( $fmanager, $$ ),
        config_root => $overlay,
    } );
    $ffiles->write( 'web_pid', "$$\n" );
    my $seen = $fmanager->running_web;
    ok( $seen && $seen->{pid} == $$ && $seen->{config_root} eq $overlay
          && $fpaths->config_root ne $overlay,
        'marker premise: overlay listener discovered, caller scope differs' );
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my ( $out, $err, $exit ) = _bounded_capture {
        system( $^X,
            '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
            '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
            '-I' . File::Spec->catdir( $repo, 'lib' ),
            File::Spec->catfile( $repo, 'bin', 'd2' ),
            'serve', '--editor', '--port', $port, '--host', '127.0.0.1' );
    };
    ok( $exit != 0
          && "$out$err" =~ /already running under a different config directory/,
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
# older whole file over the marker. Orchestrated, never
# timed out into place: one child holds the workers write
# at the save seam under a wide bound and flags its own
# completion, the premise reads the standing file while
# it holds, a second child commits --no-editor, and the
# release is written unconditionally after a short wait
# for that child - a locking fix serialises the marker
# behind the hold and produces no done flag in the wait,
# an unlocked one commits inside it, and either way the
# final file must carry both updates.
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
    my $deadline = time() + 30;
    select( undef, undef, undef, 0.05 ) while !-e $go && time() < $deadline;
    return $original->(@_);
};
$config->save_global_web_workers(3);
open my $done, '>', $loaded . '-done' or die $!; close $done;
CHILD
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X,
        '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
        '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
        '-I' . File::Spec->catdir( $repo, 'lib' ),
        $script, $fresh, $loaded, $go ], {} );
    my $marker_script = File::Spec->catfile( $fresh, 'marker.pl' );
    _wfile( $marker_script, <<'CHILD', 0644 );
use strict; use warnings;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
my ( $fresh, $done ) = @ARGV;
open my $started, '>', $done . '-started' or die $!; close $started;
my $paths = Developer::Dashboard::PathRegistry->new( home => $fresh );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
$config->save_global_web_settings( no_editor => 1 );
open my $fh, '>', $done or die $!; close $fh;
CHILD
    my $deadline = time() + 10;
    select( undef, undef, undef, 0.05 ) while !-e $loaded && time() < $deadline;
    my $held = $fconfig->web_settings;
    ok( -e $loaded && !-e "$loaded-done"
          && ( $held->{workers} // 0 ) == 1 && ( $held->{no_editor} // 1 ) == 0,
        'lost update premise: workers save loaded and holds at the seam, the file still workers 1 and editable' )
      or diag "workers=$held->{workers} no_editor=$held->{no_editor}";
    my $marker_done = File::Spec->catfile( $fresh, 'marker-done' );
    my $marker_pid  = Developer::Dashboard::GoRoutine::spawn(
        [ $^X,
        '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
        '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
        '-I' . File::Spec->catdir( $repo, 'lib' ),
        $marker_script, $fresh, $marker_done ], {} );
    # Startup is not part of the wait: the marker child
    # flags itself started before its save, and only then
    # does the short wait run, so a slow spawn can no longer
    # release the workers save before the marker even ran
    # and green this cell vacuously. What remains is honest
    # timing, named: an unlocked save already running must
    # commit inside three seconds, a locked one cannot.
    my $start_deadline = Time::HiRes::time() + 30;
    select( undef, undef, undef, 0.05 )
      while !-e "$marker_done-started" && Time::HiRes::time() < $start_deadline;
    my $wait = Time::HiRes::time() + 3;
    select( undef, undef, undef, 0.05 )
      while !-e $marker_done && Time::HiRes::time() < $wait;
    _wfile( $go, "go\n", 0644 );
    _bounded_wait($pid);
    _bounded_wait($marker_pid);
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
        # Each case is its own start: the allowed case
        # records a live serve, and the 479 standing
        # guard rightly refuses the next start over it
        # before contention is ever judged.
        $manager->_cleanup_web_files;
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
    # The POSIX path judges the same contract, every case,
    # never only the allowed one: a filter dropped from
    # one start path alone must fail here.
    for my $case (@cases) {
        my ( $name, $host, $map, $allowed ) = @{$case};
        $addrs = $map;
        $manager->_cleanup_web_files;
        my $started = eval {
            $manager->_start_web_background(
                host => $host, port => 17923, workers => 1, ssl => 0 );
        };
        my $error = $@ // '';
        if ($allowed) {
            is( $started, $spawned,
                "posix start: a foreign listener on $name does not kill the serve" )
              or diag "error=$error";
        }
        else {
            ok( !defined $started && $error =~ /held by process/,
                "posix start: a foreign listener on $name still refuses loudly" )
              or diag "started=" . ( $started // 'undef' ) . " error=$error";
        }
    }
    Developer::Dashboard::GoRoutine::terminate_process( $_, 'KILL' )
      for ( $spawned, $foreign );
    _bounded_wait($_) for ( $spawned, $foreign );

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
    # A second real listener on another specific address,
    # same port: one attribution could be a constant, two
    # distinct ones cannot. Where the loopback does not
    # separate the addresses the bind itself fails.
  SKIP: {
        my $second = IO::Socket::INET->new(
            LocalAddr => '127.0.0.2', LocalPort => $sock->sockport,
            Listen => 1, ReuseAddr => 1 );
        skip 'this loopback does not separate 127.0.0.1 from 127.0.0.2', 1
          if !$second;
        my $both = $manager->_listener_addrs_for_port( $sock->sockport );
        ok( $both->{$$}
              && grep( { $_ eq '127.0.0.1' } @{ $both->{$$} } )
              && grep( { $_ eq '127.0.0.2' } @{ $both->{$$} } ),
            'address source: two listeners on one port keep their distinct addresses' )
          or diag 'addrs=' . join( ',', @{ $both->{$$} || [] } );
        close $second;
    }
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
# Symmetric confinement (Ryan's ruling, 18 Dec): home
# itself is one scope, not every scope, in both
# directions - so this cell saves the operator choice
# for the spoof repo's own root, never at home. The
# standing home choice is first turned the contrary way
# (--editor), so the cell cannot pass on any home
# fallback: only the repo root's own explicit --no-editor
# can refuse the action below, and a fix that drops the
# home fallback keeps this green while the home-cwd
# cells at the end of the file judge the fallback itself.
{
    chdir $home or die "chdir $home: $!";
    my $repo = File::Spec->catdir( $home, 'spoof-repo' );
    make_path($repo);
    $config->save_global_web_settings( no_editor => 0 );
    my $scfg = Developer::Dashboard::Config->new(
        files => $files, paths => $paths, repo_root => $repo );
    $scfg->save_global_web_settings( no_editor => 1 );
    my $layer = File::Spec->catdir( $repo, '.developer-dashboard' );
    _wfile( File::Spec->catfile( $layer, 'config', 'config.json' ),
        qq|{"web":{"no_editor":0,"no_editor_explicit":1}}\n|, 0644 );
    chdir $repo or die "chdir $repo: $!";
    ok( $paths->runtime_root eq $layer,
        'spoof premise: the repo project layer is the writable root' )
      or diag 'runtime_root=' . $paths->runtime_root;
    is( $scfg->web_settings->{no_editor}, 1,
        'a project layer marker cannot cancel the explicit --no-editor for its own root' );
    my $before = _count('action.runs');
    my ( $code, $body ) = _req( _app($scfg),
        path => '/app/acted/action/go', method => 'POST', body => '' );
    chdir $home or die "chdir $home: $!";
    ok( $code == 403 && $body =~ /read-only no-editor/i
          && _count('action.runs') == $before,
        'project layer spoof: the action is still refused' )
      or diag "code=$code body=$body count=" . _count('action.runs') . " before=$before";
    # Restore the standing home read-only choice the
    # shared fixture carried into this cell, so no later
    # cell inherits the contrary home scope staged above.
    $config->save_global_web_settings( no_editor => 1 );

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
    my $deadline = time() + 30;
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
    # An atomic create-if-absent fix (O_EXCL) never reaches
    # either seam and seeds the file outright; that shape
    # cannot rename over a standing choice by construction,
    # so it is not false-redded here. The race is judged
    # only where init actually holds at a seam, and the
    # seeded shape still owes the choice surviving after it.
    my $init_held = -e $held ? 1 : 0;
    ok( ( $init_held && !-e $cfg_file ) || ( !$init_held && -e $cfg_file ),
        'init premise: init holds at a seam with nothing seeded, or created the file atomically' );
    $fcfg->save_global_web_settings( no_editor => 1 );
    _wfile( $go, "go\n", 0644 );
    _bounded_wait($pid);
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
# different specific address never does. Correction from
# the re-check: with the started pid DEAD, whether a
# contending listener is the replacement wrapper or a
# foreign process is unruled, and the loud-contention
# cells at the end of this file judge a live own serve.
# So the contending cells here allow either safe outcome,
# ready as the replacement or a die naming the listener,
# and never crash the suite on the die; the bystander on
# another address must still never make it ready. Listener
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
    _bounded_wait($dead);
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
        my $answer = eval { $manager->_web_runtime_ready( $dead, 17924, '127.0.0.1' ) };
        my $error  = $@ // '';
        my $got    = $answer ? 1 : 0;
        local $TODO = $ready ? 'adjacent follow-up: dead-child contention outcome' : undef;
        ok( $ready
              ? ( $got || $error =~ /\b\Q$other\E\b/ )
              : ( !$got && $error eq '' ),
            $ready
              ? "readiness: a contending listener on $name beside a dead child reads ready or dies naming it, never silent"
              : "readiness: a bystander on $name never makes a dead child ready" )
          or diag "got=$got error=$error";
        if ( !$ready ) {
            my $after = $manager->web_state || {};
            ok( ( $after->{pid} || 0 ) == $dead
                  && ( $files->read('web_pid') // '' ) =~ /^\Q$dead\E\s*\z/,
                'readiness: the state still names the dead child, bystander never adopted' )
              or diag 'state pid=' . ( $after->{pid} // 'none' );
        }
    }
    Developer::Dashboard::GoRoutine::terminate_process( $other, 'KILL' );
    _bounded_wait($other);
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
    ok( grep( { $_ == 111 } @named ) && grep( { $_ == 222 } @named ),
        'a hostname host falls back port-only: both listeners stand contending' )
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
# the bystander. Native branch only (Ryan ruling 19 Dec
# 2026, proof 1322): is_windows was stubbed while the
# identity gate stayed real platform, so the simulated
# branch starved of every token road - Windows branch on
# a Mac has no procfs or CIM and _identity_token closes
# the ps epoch where is_windows; posix branch on Windows
# has no procfs or ps and the stub kept CIM out. Linux
# passed only because procfs is read first. Never stub
# the identity seam to stage it: off-platform cells are
# honestly skipped by name, and each branch is proven
# native on its own leg - posix on Linux and macOS,
# windows on Windows, over that leg real table.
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
    my $native_windows = $^O eq 'MSWin32' ? 1 : 0;
    for my $branch ( [ 'posix', 0 ], [ 'windows', 1 ] ) {
        my ( $name, $windows ) = @{$branch};
        if ( $windows != $native_windows ) {
            SKIP: {
                skip "stop $name: native-only cell - the identity gate reads the real platform table, so the $name branch cannot be staged on $^O without stubbing the identity seam; proven native on its own leg",
                  3;
            }
            next;
        }
        my @signals;
        my ( $own_gone, $late_gone, $polls_after_late ) = ( 0, 0, 0 );
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_stop_websocket_companion =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::running_web =
          sub { return undef };
        # Issue 479: our serve stands on its record's own
        # token and the late generation on this runtime's
        # serve marker; the bystander carries neither.
        # The old trusted-pid and empty-table stubs are
        # gone: trust is the identity gate's now, and the
        # gate judges the real table.
        my %own_identity = _identity_fields( $manager, $own );
        local *Developer::Dashboard::RuntimeManager::web_state = sub {
            return { pid => $own, host => '127.0.0.1', port => 17926,
                status => 'running', %own_identity };
        };
        local *Developer::Dashboard::RuntimeManager::_read_process_env_marker =
          _serve_marker_reader( $paths->state_root, $late );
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
        ok( $polls_after_late >= 1 && $polls_after_late <= 3,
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
    _bounded_wait($_) for @spawned;
}

# The canonical home directory appearing must not lose the
# choice: with only ~/.d2 standing, home_runtime_path
# selects the alias (PathRegistry _layer_dir_for) and the
# explicit marker is saved there; the moment
# ~/.developer-dashboard exists - any fresh layer, install
# or other tool can create it - the selection flips to the
# canonical name, Config _operator_config_file reads only
# that file, finds no marker, and the repo value wins
# again. One repo root stands throughout each cell, so a
# marker keyed by root is judged on the same root it was
# saved for, and nothing here asserts the marker's schema:
# only the policy in web_settings is pinned. The symmetric
# --editor cell stops an any-marker-means-read-only fix,
# and the no-marker guard keeps the plain merge.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
    delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
    my $stage = sub {
        my ($repo_no_editor) = @_;
        my $fresh = tempdir( CLEANUP => 1 );
        my $repo  = File::Spec->catdir( $fresh, 'repo' );
        _wfile( File::Spec->catfile( $repo, '.developer-dashboard.json' ),
            qq|{"web":{"no_editor":$repo_no_editor}}\n|, 0644 );
        make_path( File::Spec->catdir( $fresh, '.d2' ) );
        my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
        my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
        my $fcfg   = Developer::Dashboard::Config->new(
            files => $ffiles, paths => $fpaths, repo_root => $repo );
        return ( $fresh, $repo, $fcfg );
    };
    for my $case (
        [ 1, 'false', '--no-editor' ],
        [ 0, 'true',  '--editor' ],
      )
    {
        my ( $choice, $repo_value, $flag ) = @{$case};
        my ( $fresh, $repo, $fcfg ) = $stage->($repo_value);
        local $ENV{HOME} = $fresh;
        chdir $repo or die "chdir $repo: $!";
        my $canonical = File::Spec->catdir( $fresh, '.developer-dashboard' );
        $fcfg->save_global_web_settings( no_editor => $choice );
        ok( !-d $canonical && $fcfg->web_settings->{no_editor} == $choice,
            "canonical-appears premise: only .d2 stands, explicit $flag in force" );
        make_path($canonical);
        my $after = $fcfg->web_settings->{no_editor};
        chdir $home or die "chdir $home: $!";
        is( $after, $choice,
            "explicit $flag saved under .d2 survives .developer-dashboard appearing" );
    }
    my ( $fresh, $repo, $fcfg ) = $stage->('false');
    local $ENV{HOME} = $fresh;
    chdir $repo or die "chdir $repo: $!";
    make_path( File::Spec->catdir( $fresh, '.developer-dashboard' ) );
    my $normal = $fcfg->web_settings->{no_editor};
    chdir $home or die "chdir $home: $!";
    is( $normal, 0,
        'canonical-appears guard: no explicit choice, the repo value still applies' );
}

# The readiness probe must knock on the requested host:
# _port_accepting_connections takes a port only and always
# connects to 127.0.0.1, so after the contending filter
# has rightly excluded a 127.0.0.1 bystander from a
# 127.0.0.2 serve, the probe re-admits it - ungated in the
# Windows branch, and in the POSIX branch whenever the
# recorded runtime matches, which a dead child with its
# state standing does. The cells above stub the probe to
# 0, so this one leaves it real: a real listener on
# 127.0.0.1 alone, no socket on 127.0.0.2, enumeration and
# the address map at the established seams, both branches
# on every leg, polls bounded. The guard is the probe's
# own reason to exist: enumeration sees nobody, the
# requested host accepts, and the serve still reads ready,
# so deleting the fallback is not a fix.
{
    chdir $home or die "chdir $home: $!";
    # Nobody accepts, so every probe connection stays in
    # the queue: a backlog of 1 fills on the premise and
    # the probe then reads a live listener as dead.
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 128, ReuseAddr => 1,
    ) or die "listen: $!";
    my $port = $listener->sockport;
    my $accepts = sub {
        my ($host) = @_;
        my $sock = IO::Socket::INET->new(
            PeerAddr => $host, PeerPort => $port, Proto => 'tcp', Timeout => 1 );
        return 0 if !$sock;
        close $sock;
        return 1;
    };
    my $usable = $accepts->('127.0.0.1') && !$accepts->('127.0.0.2');
    SKIP: {
        skip 'this loopback does not separate 127.0.0.1 from 127.0.0.2', 5
          if !$usable;
        ok( $usable,
            'probe premise: a real listener accepts on 127.0.0.1, nothing on 127.0.0.2' );
        my $manager = Developer::Dashboard::RuntimeManager->new(
            app_builder => sub { die "app_builder must not be reached\n" },
            config => $config, files => $files, paths => $paths,
            runner => Developer::Dashboard::CollectorRunner->new(
                collectors => Developer::Dashboard::Collector->new( paths => $paths ),
                config => $config, files => $files, paths => $paths ),
        );
        my $dead = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'exit 0' ], {} );
        _bounded_wait($dead);
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS} = 3;
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS} = 2;
        my %state = ( host => '127.0.0.2', port => $port, workers => 1,
            ssl => 0, status => 'running', pid => $dead );
        my @listed;
        my $windows;
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::is_windows =
          sub { return $windows };
        local *Developer::Dashboard::RuntimeManager::running_web =
          sub { return { %state } };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
          sub { return @listed };
        local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
          sub { return { $$ => ['127.0.0.1'] } };
        local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval =
          sub { return 0.01 };
        for my $branch ( [ 'posix', 0 ], [ 'windows', 1 ] ) {
            my ($name) = @{$branch};
            $windows = $branch->[1];
            @listed = ($$);
            $state{host} = '127.0.0.2';
            is( $manager->_web_runtime_ready( $dead, $port, '127.0.0.2' ) ? 1 : 0, 0,
                "readiness $name: the probe never re-admits a 127.0.0.1 bystander to a 127.0.0.2 serve" );
            @listed = ();
            $state{host} = '127.0.0.1';
            is( $manager->_web_runtime_ready( $dead, $port, '127.0.0.1' ) ? 1 : 0, 1,
                "readiness $name guard: the requested host accepting still reads ready" );
        }
    }
    close $listener;
}

# One directory, two spellings, no deadlock: a relative
# DEVELOPER_DASHBOARD_RUNTIME_LAYERS=.developer-dashboard
# is the home runtime directory itself, but the save lock
# cache is keyed by path string, so the layered hold
# (.developer-dashboard/config/config.json.lock) and the
# operator hold (the same file spelled absolute) are two
# cache entries and two handles, and the second blocking
# flock waits on the first for ever - in one process,
# inside one explicit save. The save runs in a child the
# parent bounds and kills, so the red is a failure, never
# a hung suite; the premise names the one directory by a
# marker file seen through both spellings, which stays
# true whether the fix absolutises the layers or keys the
# lock by identity.
{
    my $fresh = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $fresh;
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = '.developer-dashboard';
    make_path( File::Spec->catdir( $fresh, '.developer-dashboard' ) );
    _wfile( File::Spec->catfile( $fresh, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":false}}\n|, 0644 );
    chdir $fresh or die "chdir $fresh: $!";
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my $fcfg   = Developer::Dashboard::Config->new(
        files => $ffiles, paths => $fpaths, repo_root => $fresh );
    _wfile( File::Spec->catfile( $fpaths->runtime_root, '546-same-dir' ),
        "same\n", 0644 );
    ok( -e File::Spec->catfile( $fpaths->home_runtime_path, '546-same-dir' ),
        'lock premise: the relative runtime layer is the home runtime directory' )
      or diag 'runtime_root=' . $fpaths->runtime_root
        . ' home_runtime_path=' . $fpaths->home_runtime_path;
    my $done = File::Spec->catfile( $fresh, 'save-done' );
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $script = File::Spec->catfile( $fresh, 'relative-save.pl' );
    _wfile( $script, <<'CHILD', 0644 );
use strict; use warnings;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
my ( $fresh, $done ) = @ARGV;
$ENV{HOME} = $fresh;
$ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = '.developer-dashboard';
delete $ENV{DEVELOPER_DASHBOARD_CONFIGS};
delete $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
delete $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
chdir $fresh or die "chdir $fresh: $!";
my $paths = Developer::Dashboard::PathRegistry->new( home => $fresh );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new(
    files => $files, paths => $paths, repo_root => $fresh );
my $saved = eval { $config->save_global_web_settings( no_editor => 1 ); 1 };
my $error = $@ // '';
open my $fh, '>:raw', $done or die "write $done: $!";
print {$fh} $saved ? "ok\n" : "error: $error";
close $fh;
CHILD
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X,
        '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
        '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
        '-I' . File::Spec->catdir( $repo, 'lib' ),
        $script, $fresh, $done ], {} );
    my $deadline = time() + 15;
    select( undef, undef, undef, 0.05 ) while !-e $done && time() < $deadline;
    Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' )
      if !-e $done;
    _bounded_wait($pid);
    my $outcome = '';
    if ( open my $fh, '<:raw', $done ) { local $/; $outcome = <$fh> // ''; close $fh }
    ok( $outcome eq "ok\n",
        'an explicit save over one directory in two spellings completes, never deadlocks' )
      or diag $outcome eq '' ? 'no outcome inside 15 seconds: the save hung'
        : "outcome=$outcome";
    my $after = $fcfg->web_settings->{no_editor};
    chdir $home or die "chdir $home: $!";
    is( $after, 1,
        'the relative-layer explicit --no-editor stands against the repo false' );
}

# Relative environment roots answer absolute, everywhere:
# dashboards_root absolutises a relative
# DEVELOPER_DASHBOARD_BOOKMARKS, but dashboards_roots and
# dashboards_layers hand the relative string back, so the
# same setting names one directory at save time and
# whichever directory the working directory makes of it at
# lookup time; config_layers does the same to a relative
# DEVELOPER_DASHBOARD_CONFIGS that config_root and
# config_roots absolutise. Sameness is a marker file seen
# through every spelling, not a string, so any absolute
# spelling of the right directory passes.
{
    my $fresh = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $fresh;
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
    local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = 'pages';
    local $ENV{DEVELOPER_DASHBOARD_CONFIGS}   = 'relative-configs';
    chdir $fresh or die "chdir $fresh: $!";
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $absolute_same = sub {
        my ( $marker, @dirs ) = @_;
        return @dirs
          && !grep( { !File::Spec->file_name_is_absolute($_) } @dirs )
          && !grep( { !-e File::Spec->catfile( $_, $marker ) } @dirs );
    };
    _wfile( File::Spec->catfile( $fpaths->dashboards_root, '546-pages' ),
        "pages\n", 0644 );
    my @dashboard_roots  = $fpaths->dashboards_roots;
    my @dashboard_layers = $fpaths->dashboards_layers;
    my @dashboards = ( $fpaths->dashboards_root, @dashboard_roots, @dashboard_layers );
    ok( @dashboard_roots && @dashboard_layers
          && $absolute_same->( '546-pages', @dashboards ),
        'relative bookmarks: root, roots and layers are all absolute, one directory' )
      or diag 'dashboards=' . join( ',', @dashboards );
    _wfile( File::Spec->catfile( $fpaths->config_root, '546-configs' ),
        "configs\n", 0644 );
    my @config_roots  = $fpaths->config_roots;
    my @config_layers = $fpaths->config_layers;
    my @configs = ( $fpaths->config_root, @config_roots, @config_layers );
    ok( @config_roots && @config_layers
          && $absolute_same->( '546-configs', @configs ),
        'relative configs: root, roots and layers are all absolute, one directory' )
      or diag 'configs=' . join( ',', @configs );
    # Guard: absolute settings keep naming their own
    # directory through every accessor.
    my $pages_dir   = File::Spec->catdir( $fresh, 'elsewhere-pages' );
    my $configs_dir = File::Spec->catdir( $fresh, 'elsewhere-configs' );
    local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS} = $pages_dir;
    local $ENV{DEVELOPER_DASHBOARD_CONFIGS}   = $configs_dir;
    my $gpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    _wfile( File::Spec->catfile( $gpaths->dashboards_root, '546-pages' ),
        "pages\n", 0644 );
    _wfile( File::Spec->catfile( $gpaths->config_root, '546-configs' ),
        "configs\n", 0644 );
    my @guard_pages = ( $gpaths->dashboards_root,
        $gpaths->dashboards_roots, $gpaths->dashboards_layers );
    my @guard_configs = ( $gpaths->config_root,
        $gpaths->config_roots, $gpaths->config_layers );
    chdir $home or die "chdir $home: $!";
    ok( $absolute_same->( '546-pages', @guard_pages )
          && $absolute_same->( '546-configs', @guard_configs ),
        'absolute guard: absolute bookmarks and configs stay one directory each' )
      or diag 'pages=' . join( ',', @guard_pages )
        . ' configs=' . join( ',', @guard_configs );
}


# Machine clients, socket reads and the body-carried page
# token. Every request above is loopback-admin, so the
# api-key tier is unproven; the socket block never sends
# either read subscription, so "reads stay" is unproven
# there; and the root body-token cell above stands with no
# saved index, where the fall-through no-editor answer
# hides that the token is read from the query alone. Each
# block builds its own home, so an api.json, a saved index
# or a flipped setting can never reach another cell.
{
    require Digest::SHA;
    require JSON::PP;

    my $fresh_stack = sub {
        my $h       = tempdir( CLEANUP => 1 );
        my $p       = Developer::Dashboard::PathRegistry->new( home => $h );
        my $f       = Developer::Dashboard::FileRegistry->new( paths => $p );
        my $store   = Developer::Dashboard::PageStore->new( paths => $p );
        my $inds    = Developer::Dashboard::IndicatorStore->new( paths => $p );
        my $stack   = {
            home => $h, paths => $p, files => $f, store => $store,
            config => Developer::Dashboard::Config->new( files => $f, paths => $p ),
            auth   => Developer::Dashboard::Auth->new( files => $f, paths => $p ),
            sessions => Developer::Dashboard::SessionStore->new( paths => $p ),
        };
        my $runtime = Developer::Dashboard::PageRuntime->new( paths => $p );
        my $prompt  = Developer::Dashboard::Prompt->new( paths => $p, indicators => $inds );
        my $actions = Developer::Dashboard::ActionRunner->new( files => $f, paths => $p );
        # A fresh Config per phase: the explicit choice is
        # saved first, then the app is built over it, as the
        # blocks above do. An app from an earlier phase is
        # never reused after the setting flips.
        $stack->{app} = sub {
            my ($no_editor) = @_;
            my $cfg = Developer::Dashboard::Config->new( files => $f, paths => $p );
            $cfg->save_global_web_settings( no_editor => $no_editor );
            return Developer::Dashboard::Web::App->new(
                actions => $actions, auth => $stack->{auth}, config => $cfg,
                pages => $store, prompt => $prompt, runtime => $runtime,
                resolver => Developer::Dashboard::PageResolver->new(
                    actions => $actions, config => $cfg, pages => $store, paths => $p ),
                sessions => $stack->{sessions},
            );
        };
        $stack->{count} = sub {
            my ($name) = @_;
            my $path = File::Spec->catfile( $h, $name );
            return 0 if !-e $path;
            open my $fh, '<:raw', $path or die "read $path: $!";
            local $/;
            my $bytes = <$fh>;
            close $fh;
            return scalar( () = ( $bytes // '' ) =~ /run/g );
        };
        return $stack;
    };

    # _req pins the loopback-admin caller, so this twin
    # takes the caller as given and also hands back the
    # content type and headers (the JSON denial, the index
    # redirect's Location).
    my $request_as = sub {
        my ( $a, %args ) = @_;
        my $r    = $a->handle(%args);
        my $body = $r->[2];
        if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
            my $out = '';
            $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
            $body = $out;
        }
        return ( $r->[0], defined $body ? $body : '', $r->[1] // '', $r->[3] || {} );
    };

    # 9a. A valid machine key is not the operator. The
    # registered route is authorised in authorize_request
    # and only then reaches the ajax handler, whose first
    # line is the gate, so read-only must refuse a keyed
    # client by name exactly as it refuses the browser.
    # Fixture shape from t/101: config/api.json holds the
    # sha256 of the secret beside the ajax allowlist, the
    # headers are x-dd-api-key and x-dd-api-secret, and a
    # non-loopback remote_addr under a non-loopback host is
    # what makes the caller non-admin (either alone is not
    # the point: the loopback shortcut wants both local).
    # The action path is listed in the allowlist on purpose:
    # registration only ever covers /ajax paths, so no key
    # can carry an action, listed or not.
    {
        my $s = $fresh_stack->();
        local $ENV{HOME} = $s->{home};
        chdir $s->{home} or die "chdir $s->{home}: $!";
        my $script = File::Spec->catfile( $s->{home}, 'api-action.pl' );
        _wfile( $script, _counter_code( 'api-action.runs', 'API_ACTION_RAN' ), 0644 );
        $s->{config}->save_global( { providers => [ {
            id => 'acted', title => 'Acted', body => 'acted body',
            actions => [ {
                id => 'go', kind => 'command',
                command => ( $^O eq 'MSWin32' ? '& ' : '' ) . "'$^X' '$script'",
                cwd => $s->{home},
            } ],
        } ] } );
        _wfile( File::Spec->catfile( $s->{paths}->dashboards_root, 'ajax', 'probe.txt' ),
            _counter_code( 'api-ajax.runs', 'API_AJAX_RAN' ), 0700 );
        _wfile( File::Spec->catfile( $s->{paths}->config_root, 'api.json' ),
            '{"machine":{"secret":"'
              . Digest::SHA::sha256_hex('machine-secret-546')
              . '","ajax":["/ajax/probe.txt","/app/acted/action/go"]}}' . "\n",
            0644 );
        my %outsider = ( remote_addr => '203.0.113.7' );
        my %keyed    = (
            host              => 'helper.example:7890',
            'x-dd-api-key'    => 'machine',
            'x-dd-api-secret' => 'machine-secret-546',
        );
        is( $s->{auth}->trust_tier(
                remote_addr => '203.0.113.7', host => 'helper.example:7890' ),
            'helper',
            'api-key premise: the caller is non-admin, never loopback' );
        my $normal = $s->{app}->(0);
        my ( $code, $body ) = $request_as->( $normal, %outsider,
            path => '/ajax/probe.txt', query => 'type=text', headers => \%keyed );
        ok( $code == 200 && $body =~ /API_AJAX_RAN/ && $s->{count}->('api-ajax.runs') == 1,
            'api-key ajax, control: a valid key executes the registered route in normal mode' )
          or diag "code=$code body=$body count=" . $s->{count}->('api-ajax.runs');
        my ( $ncode, $nbody, $ntype ) = $request_as->( $normal, %outsider,
            path => '/ajax/probe.txt', query => 'type=text',
            headers => { host => 'helper.example:7890' } );
        ok( $ncode == 403 && $ntype =~ m{application/json}
              && $nbody =~ /"status"\s*:\s*"forbidden"/
              && $s->{count}->('api-ajax.runs') == 1,
            'api-key guard: no credentials on the registered route is the 403 JSON denial' )
          or diag "code=$ncode type=$ntype body=$nbody count=" . $s->{count}->('api-ajax.runs');
        my ( $acode, $abody ) = $request_as->( $normal,
            path => '/app/acted/action/go', method => 'POST', body => '',
            remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
        ok( $acode == 200 && $s->{count}->('api-action.runs') == 1,
            'api-key action, control: the action itself executes for the loopback operator' )
          or diag "code=$acode body=$abody count=" . $s->{count}->('api-action.runs');
        my ( $kcode, $kbody ) = $request_as->( $normal, %outsider,
            path => '/app/acted/action/go', method => 'POST', body => '',
            headers => \%keyed );
        ok( $kcode == 401 && $s->{count}->('api-action.runs') == 1,
            'api-key action: a valid key never authorises an action, even listed in api.json' )
          or diag "code=$kcode body=$kbody count=" . $s->{count}->('api-action.runs');
        # A registered route carrying a caller CODE token:
        # authorisation is by path, and the token then
        # takes strict precedence over the saved file, so
        # a machine key for one saved handler is a key to
        # any code the caller encodes (probed live: 200,
        # the token counter moves, the saved file still).
        # The opt-in stands set, as in the main table.
        my $api_token = encode_payload(
            _counter_code( 'api-token.runs', 'API_TOKEN_RAN' ) );
        my $keyed_token = sub {
            my ($a) = @_;
            local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
            return $request_as->( $a, %outsider,
                path => '/ajax/probe.txt',
                query => 'type=text&token=' . uri_escape($api_token),
                headers => \%keyed );
        };
        my $ajax_before  = $s->{count}->('api-ajax.runs');
        my $token_before = $s->{count}->('api-token.runs');
        my ( $tcode, $tbody ) = _attempt( sub { $keyed_token->($normal) } );
        ok( _transient_refusal( $tcode, $tbody ) && $tbody !~ /API_TOKEN_RAN/
              && $s->{count}->('api-token.runs') == $token_before
              && $s->{count}->('api-ajax.runs') == $ajax_before,
            'api-key registered route carrying a CODE token: normal mode refuses by name, neither the token nor the saved file executes' )
          or diag "code=$tcode token=" . $s->{count}->('api-token.runs') . "/$token_before"
          . ' ajax=' . $s->{count}->('api-ajax.runs') . "/$ajax_before body="
          . substr( $tbody, 0, 200 );
        # Session and key precedence on the registered route.
        # The product reads the session first and the key only
        # when no session stands, so a valid session beside a
        # bad key acts as the helper, a forged cookie beside a
        # valid key acts as the machine, and neither credential
        # can borrow the other tier's refusal. Both valid in
        # read-only is the named gate, and the ordering beside
        # it: an unauthenticated caller meets authorisation
        # first (401 on a page, the 403 JSON denial on the
        # registered route), never the read-only sentence,
        # which would tell an outsider the mode for free.
        {
            $s->{auth}->add_user(
                username => 'keyed-helper', password => 'keyed-password-546' );
            my $session = $s->{sessions}->create(
                username => 'keyed-helper', remote_addr => '203.0.113.7' );
            my $cookie = 'dashboard_session=' . $session->{session_id};
            my %bad_key = (
                host => 'helper.example:7890',
                'x-dd-api-key' => 'machine', 'x-dd-api-secret' => 'wrong-546',
            );
            for my $cell (
                [ 'valid session beside a bad key',
                    { %bad_key, cookie => $cookie } ],
                [ 'forged cookie beside a valid key',
                    { %keyed, cookie => 'dashboard_session=forged-546' } ],
                [ 'both valid', { %keyed, cookie => $cookie } ],
              )
            {
                my ( $name, $headers ) = @{$cell};
                my $before = $s->{count}->('api-ajax.runs');
                my ( $code, $body ) = $request_as->( $normal, %outsider,
                    path => '/ajax/probe.txt', query => 'type=text', headers => $headers );
                ok( $code == 200 && $body =~ /API_AJAX_RAN/
                      && $s->{count}->('api-ajax.runs') == $before + 1,
                    "session and key, $name, control: normal mode acts once on the standing credential" )
                  or diag "code=$code count=" . $s->{count}->('api-ajax.runs') . "/$before";
            }
            my $ro_keyed = $s->{app}->(1);
            for my $cell (
                [ 'both valid', { %keyed, cookie => $cookie }, 403, qr/read-only no-editor/i ],
                [ 'valid session beside a bad key',
                    { %bad_key, cookie => $cookie }, 403, qr/read-only no-editor/i ],
                [ 'forged cookie and no key on the registered route',
                    { host => 'helper.example:7890',
                      cookie => 'dashboard_session=forged-546' },
                    403, qr/"status"\s*:\s*"forbidden"/ ],
              )
            {
                my ( $name, $headers, $want, $marker ) = @{$cell};
                my $before = $s->{count}->('api-ajax.runs');
                my ( $code, $body ) = $request_as->( $ro_keyed, %outsider,
                    path => '/ajax/probe.txt', query => 'type=text', headers => $headers );
                ok( $code == $want && $body =~ $marker
                      && $s->{count}->('api-ajax.runs') == $before,
                    "session and key, $name: read-only answers $want as judged, nothing executes" )
                  or diag "code=$code body=" . substr( $body, 0, 160 );
            }
            my ( $ucode, $ubody ) = $request_as->( $ro_keyed, %outsider,
                path => '/app/welcome',
                headers => { host => 'helper.example:7890',
                    cookie => 'dashboard_session=forged-546' } );
            ok( $ucode == 401 && $ubody !~ /read-only no-editor/i,
                'ordering: an unauthenticated page read in read-only is the 401 challenge, never the mode sentence' )
              or diag "code=$ucode body=" . substr( $ubody, 0, 160 );
        }
        my $ro_app = $s->{app}->(1);
        # Captured BEFORE the request (Ruth): after it, a
        # gate that executed and then refused greened.
        $ajax_before  = $s->{count}->('api-ajax.runs');
        $token_before = $s->{count}->('api-token.runs');
        my ( $rcode, $rbody ) = $request_as->( $ro_app, %outsider,
            path => '/ajax/probe.txt', query => 'type=text', headers => \%keyed );
        my ( $rtcode, $rtbody ) = _attempt( sub { $keyed_token->($ro_app) } );
        chdir $home or die "chdir $home: $!";
        ok( $rcode == 403 && $rbody =~ /read-only no-editor/i
              && $s->{count}->('api-ajax.runs') == $ajax_before,
            'api-key ajax: read-only refuses a valid machine key by name and nothing executes' )
          or diag "code=$rcode body=$rbody count=" . $s->{count}->('api-ajax.runs');
        ok( $rtcode == 403 && $rtbody =~ /read-only no-editor/i
              && $rtbody !~ /API_TOKEN_RAN/
              && $s->{count}->('api-token.runs') == $token_before
              && $s->{count}->('api-ajax.runs') == $ajax_before,
            'api-key registered route carrying a CODE token: read-only refuses by name, neither counter moves' )
          or diag "code=$rtcode token=" . $s->{count}->('api-token.runs') . "/$token_before"
          . ' body=' . substr( $rtbody, 0, 200 );
    }

    # 9b. Socket reads stay reads. The gate refuses attach
    # and every command but the built-in status, and the
    # collectors stream is a read; nothing above ever sends
    # either subscription, so a gate widened to every kind
    # would pass the whole file while breaking the header
    # and the status page in read-only. The block above
    # stops every server it starts and keeps its probe
    # lexicals inside its own SKIP, so this starts its own
    # server the same way, read-only from the start. The
    # command refusal on the same connection is the premise
    # that this server really is read-only: the gate stands
    # before command resolution, so even an absent command
    # is refused by policy, and the two reads cannot be
    # passing because the setting never landed.
    SKIP: {
        skip 'this perl is built without interpreter threads', 3
          if !$Config::Config{useithreads};
        require Developer::Dashboard::WebSocket;
        my $s = $fresh_stack->();
        local $ENV{HOME} = $s->{home};
        chdir $s->{home} or die "chdir $s->{home}: $!";
        $s->{auth}->add_user(
            username => 'ws-reads-helper', password => 'ws-reads-password' );
        my $session = $s->{sessions}->create(
            username => 'ws-reads-helper', remote_addr => '127.0.0.1' );
        my $port = Local::WebSocketProbe::free_port();
        my $cfg  = Developer::Dashboard::Config->new(
            files => $s->{files}, paths => $s->{paths} );
        $cfg->save_global_web_settings(
            host => '127.0.0.1', websocket_port => $port, no_editor => 1 );
        my $server = Developer::Dashboard::WebSocket->new(
            paths => $s->{paths}, idle_seconds => 5 );
        $server->start;
        my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port,
            cookie => 'dashboard_session=' . $session->{session_id} );
        my @frames;
        if ($sock) {
            Local::WebSocketProbe::ws_send_text( $sock, 'ws:cmd@absent.probe' );
            Local::WebSocketProbe::ws_send_text( $sock, 'ws:collectors' );
            Local::WebSocketProbe::ws_send_text( $sock, 'ws:cmd@d2.ws.status' );
            @frames = Local::WebSocketProbe::ws_collect_text( $sock, 4 );
            close $sock;
        }
        eval { $server->stop };
        chdir $home or die "chdir $home: $!";
        # Judged envelope by envelope, never on the joined
        # text: a status row names the collectors identity
        # inside its payload, so a text match could pass on
        # the other subscription's frame.
        my $json = JSON::PP->new;
        my @envs = grep { ref $_ eq 'HASH' && defined $_->{identity} }
          map { eval { $json->decode($_) } } @frames;
        my $shown = substr( join( "\n", @frames ), 0, 2000 );
        my $for   = sub { my ($id) = @_; return grep { $_->{identity} eq $id } @envs };
        my @refused = $for->('ws:cmd@absent.probe');
        ok( @refused && ( $refused[0]{kind} // '' ) eq 'refusal'
              && ( $refused[0]{payload} // '' ) =~ /read-only|no-editor/i,
            'socket reads premise: this server refuses a command as read-only' )
          or diag "frames=$shown";
        my @collectors = $for->('ws:collectors');
        ok( ( grep {
                    ( $_->{kind} // '' ) eq 'output'
                      && ref $_->{payload} eq 'HASH'
                      && ref $_->{payload}{array} eq 'ARRAY'
                      && ref $_->{payload}{hash} eq 'HASH'
                } @collectors )
              && !( grep { ( $_->{kind} // '' ) eq 'refusal' } @collectors ),
            'socket collectors: read-only still answers with the collectors payload, no refusal' )
          or diag "frames=$shown";
        my @status = $for->('ws:cmd@d2.ws.status');
        ok( ( grep {
                    ( $_->{kind} // '' ) eq 'output'
                      && ref $_->{payload} eq 'HASH'
                      && exists $_->{payload}{server_uptime_seconds}
                      && exists $_->{payload}{live_subscriptions}
                } @status )
              && !( grep { ( $_->{kind} // '' ) eq 'refusal' } @status ),
            'socket status: read-only still answers with the status summary, no refusal' )
          or diag "frames=$shown";
    }

    # 10. A CODE token beside a saved index. The main
    # table stands with no saved index, where a token
    # the gate missed could only fall through to the
    # editor or the no-editor answer; with a saved index
    # the bare root is a 302, and caller code must draw
    # the named refusal in every mode, never a redirect
    # that reads as though nothing was asked and never
    # the execution the query spelling gives today.
    # Query and both body spellings, normal and
    # read-only, the opt-in set throughout, every
    # counter judged before and after. The bare root
    # keeps its 302 in both modes: the refusal is the
    # token's, not the root's. Own home, so the saved
    # index this needs can never move an earlier cell.
    {
        my $s = $fresh_stack->();
        local $ENV{HOME} = $s->{home};
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        chdir $s->{home} or die "chdir $s->{home}: $!";
        $s->{store}->save_page( Developer::Dashboard::PageDocument->new(
            id => 'index', title => 'Index',
            layout => { body => '<div>index body</div>' },
        ) );
        my $token = $s->{store}->encode_page(
            Developer::Dashboard::PageDocument->from_instruction(
                "TITLE: T\n:--------------------------------------------------------------------------------:\nHTML: transient\n:--------------------------------------------------------------------------------:\nCODE1: "
                  . _counter_code( 'body-token.runs', 'BODY_TOKEN_RAN' ) ) );
        my %local_caller = (
            remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
        my @shapes = (
            [ 'query token', [ path => '/',
                query => 'mode=render&token=' . uri_escape($token) ] ],
            [ 'body mode=render and token', [ path => '/', method => 'POST',
                body => 'mode=render&token=' . uri_escape($token) ] ],
            [ 'body bare token', [ path => '/', method => 'POST',
                body => 'token=' . uri_escape($token) ] ],
        );
        for my $phase (
            [ 'normal mode', 0, sub { _transient_refusal( $_[0], $_[1] ) } ],
            [ 'read-only',   1,
                sub { $_[0] == 403 && $_[1] =~ /read-only no-editor/i } ],
          )
        {
            my ( $mode_name, $no_editor, $refused ) = @{$phase};
            my $a = $s->{app}->($no_editor);
            my $before = $s->{count}->('body-token.runs');
            my ( $icode, $ibody, undef, $iheaders ) =
              $request_as->( $a, %local_caller, path => '/' );
            ok( $icode == 302 && ( $iheaders->{Location} // '' ) eq '/app/index'
                  && $s->{count}->('body-token.runs') == $before,
                "saved index guard: $mode_name keeps the bare root 302 to the saved index" )
              or diag "code=$icode body=$ibody location="
              . ( $iheaders->{Location} // 'none' );
            for my $shape (@shapes) {
                my ( $name, $args ) = @{$shape};
                my $cell_before = $s->{count}->('body-token.runs');
                my ( $code, $body ) = _attempt(
                    sub { $request_as->( $a, %local_caller, @{$args} ) } );
                ok( $refused->( $code, $body ) && $code != 302
                      && $body !~ /BODY_TOKEN_RAN/
                      && $s->{count}->('body-token.runs') == $cell_before,
                    "root $name beside a saved index: $mode_name refuses the CODE token by name, never the 302, nothing executes" )
                  or diag "code=$code count=" . $s->{count}->('body-token.runs')
                  . "/$cell_before body=" . substr( $body, 0, 200 );
            }
        }
        chdir $home or die "chdir $home: $!";
    }

    # Runtime routes.json, the helper tier and the SSL
    # proxied lockout, one fresh home. A runtime alias
    # redispatches to its target, so every gated target
    # must stay gated under its alias and every read must
    # stay a read: the alias is a spelling, never a door.
    # The saved coded page under its alias runs in both
    # modes, the named residual standing honestly beside
    # the refusals. Helper and SSL cells are compact on
    # purpose - the PSGI cookie matrix carries the full
    # helper flow; here the tier and the lockout are
    # judged where they could diverge from the operator.
    # Named residuals, not judged anywhere in this file:
    # the menu helper, operator machine collectors and
    # the CLI itself, and SSL as a transport - only its
    # lockout and cookie stand here.
    {
        my $s = $fresh_stack->();
        local $ENV{HOME} = $s->{home};
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        chdir $s->{home} or die "chdir $s->{home}: $!";
        my $sep = ':' . ( '-' x 80 ) . ":\n";
        my $script = File::Spec->catfile( $s->{home}, 'rt-action.pl' );
        _wfile( $script, _counter_code( 'action.runs', 'ACTION_RAN' ), 0644 );
        $s->{config}->save_global( { providers => [ {
            id => 'acted', title => 'Acted', body => 'acted body',
            actions => [ { id => 'go', kind => 'command',
                command => ( $^O eq 'MSWin32' ? '& ' : '' ) . "'$^X' '$script'",
                cwd => $s->{home} } ],
        } ] } );
        $s->{store}->save_page( Developer::Dashboard::PageDocument->new(
            id => 'welcome', title => 'Welcome',
            layout => { body => '<div>welcome body</div>' } ) );
        $s->{store}->save_page( Developer::Dashboard::PageDocument->new(
            id => 'editable', title => 'Editable',
            layout => { body => '<div>editable-546-body</div>' } ) );
        $s->{store}->save_page( Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: Coded\n${sep}BOOKMARK: coded\n${sep}HTML: coded\n${sep}CODE1: "
              . _counter_code( 'coded.runs', 'CODED_RAN' ) ) );
        _wfile( File::Spec->catfile( $s->{paths}->dashboards_root, 'ajax', 'probe.txt' ),
            _counter_code( 'ajax.runs', 'AJAX_RAN' ), 0700 );
        _wfile( File::Spec->catfile( $s->{paths}->dashboards_root, 'fwd-root' ),
            "/?mode=render\n", 0644 );
        my $skill = File::Spec->catdir( $s->{paths}->skills_root, 'route-skill' );
        _wfile( File::Spec->catfile( $skill, 'config', 'config.json' ),
            qq|{"skill_name":"route-skill"}\n|, 0644 );
        _wfile( File::Spec->catfile( $skill, 'dashboards', 'index' ),
            "TITLE: Skill Index\n${sep}BOOKMARK: index\n${sep}HTML:\nSkill Index\n", 0644 );
        _wfile( File::Spec->catfile( $skill, 'dashboards', 'ajax', 'bar' ),
            _counter_code( 'skill.runs', 'SKILL_RAN' ), 0700 );
        _wfile( File::Spec->catfile( $skill, 'dashboards', 'public', 'js', 'probe.js' ),
            "var route546probe=1;\n", 0644 );
        _wfile( File::Spec->catfile( $s->{paths}->config_root, 'routes.json' ), <<'JSON', 0644 );
{"app":{
 "welcome":{"path":"/rt-welcome"},
 "coded":{"path":"/rt-coded"},
 "acted/action/go":{"path":"/rt-action"},
 "editable/edit":{"path":"/rt-edit"},
 "editable/source":{"path":"/rt-source"},
 "route-skill/index":{"path":"/rt-skill-page"},
 "no-such-546":{"path":"/rt-missing"},
 "fwd-root":{"path":"/rt-fwd"}},
 "ajax":{
 "probe.txt":{"path":"/rt-ajax","aliases":["/rt-ajax-alias"],"type":"text"},
 "route-skill/bar":{"path":"/rt-skill-ajax"},
 "singleton/stop":{"path":"/rt-stop"}},
 "js":{"route-skill/probe.js":{"path":"/rt-js"}}}
JSON
        my %local_caller = (
            remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
        my $ask = sub {
            my ( $a, @args ) = @_;
            return _attempt( sub { $request_as->( $a, %local_caller, @args ) } );
        };
        # Name, request, counter (undef where nothing can
        # count), the normal answer and its marker.
        my @gated = (
            [ 'ajax alias', [ path => '/rt-ajax' ], 'ajax.runs', 200, qr/AJAX_RAN/ ],
            [ 'ajax second alias', [ path => '/rt-ajax-alias' ], 'ajax.runs', 200, qr/AJAX_RAN/ ],
            [ 'skill ajax alias', [ path => '/rt-skill-ajax' ], 'skill.runs', 200, qr/SKILL_RAN/ ],
            [ 'action alias POST', [ path => '/rt-action', method => 'POST', body => '' ],
                'action.runs', 200, qr/ACTION_RAN/ ],
            [ 'editor alias', [ path => '/rt-edit' ], undef, 200, qr/instruction-form/ ],
            [ 'source alias', [ path => '/rt-source' ], undef, 200, qr/editable-546-body/ ],
            [ 'skill page alias', [ path => '/rt-skill-page' ], undef, 200, qr/Skill Index/ ],
            [ 'singleton stop alias', [ path => '/rt-stop', query => 'singleton=PROBE' ],
                undef, 204, qr/\A\z/ ],
        );
        my $normal = $s->{app}->(0);
        for my $cell (@gated) {
            my ( $name, $args, $counter, $want, $marker ) = @{$cell};
            my $before = defined $counter ? $s->{count}->($counter) : 0;
            my ( $code, $body ) = $ask->( $normal, @{$args} );
            ok( $code == $want && $body =~ $marker
                  && ( !defined $counter || $s->{count}->($counter) == $before + 1 ),
                "runtime $name, control: normal mode answers $want and the target acts" )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        {
            my $before = $s->{count}->('action.runs');
            my ( $code, $body ) = $ask->( $normal, path => '/rt-action' );
            ok( $code == 404 && $s->{count}->('action.runs') == $before,
                'runtime action alias GET: no method is minted by the alias, nothing runs' )
              or diag "code=$code body=" . substr( $body, 0, 160 );
            ( $code, $body ) = $ask->( $normal, path => '/rt-missing' );
            ok( $code == 200 && $body =~ /instruction-form/,
                'runtime missing alias, control: normal mode serves the blank template' )
              or diag "code=$code body=" . substr( $body, 0, 160 );
            ( $code, $body ) = $ask->( $normal, path => '/rt-edit', method => 'POST',
                body => 'mode=edit&instruction=' . uri_escape(
                    "TITLE: Editable\n${sep}BOOKMARK: editable\n${sep}HTML: rt-edited-body\n" ) );
            ok( $code == 200
                  && ( _bytes( $s->{store}->page_file('editable') ) // '' ) =~ /rt-edited-body/,
                'runtime editor alias POST, control: normal mode saves through the alias' )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        my @tokens = (
            [ 'ajax alias carrying a CODE token', 'token.runs',
                [ path => '/rt-ajax', query => 'type=text&token=' . uri_escape($token) ] ],
            [ 'forward alias carrying a CODE page token', 'page-token.runs',
                [ path => '/rt-fwd', query => 'token=' . uri_escape($page_token) ] ],
        );
        for my $phase (
            [ 'normal mode', $normal, sub { _transient_refusal( $_[0], $_[1] ) } ],
          )
        {
            my ( $mode, $a, $refused ) = @{$phase};
            for my $cell (@tokens) {
                my ( $name, $counter, $args ) = @{$cell};
                my $before = $s->{count}->($counter);
                my $ajax   = $s->{count}->('ajax.runs');
                my ( $code, $body ) = $ask->( $a, @{$args} );
                ok( $refused->( $code, $body ) && $s->{count}->($counter) == $before
                      && $s->{count}->('ajax.runs') == $ajax,
                    "runtime $name: $mode refuses by name, neither token nor target runs" )
                  or diag "code=$code body=" . substr( $body, 0, 160 );
            }
        }
        my @reads = (
            [ 'welcome alias', '/rt-welcome', qr/welcome body/ ],
            [ 'skill js alias', '/rt-js', qr/route546probe/ ],
        );
        my $judge_reads = sub {
            my ( $mode, $a ) = @_;
            for my $cell (@reads) {
                my ( $name, $path, $marker ) = @{$cell};
                my ( $code, $body ) = $ask->( $a, path => $path );
                ok( $code == 200 && $body =~ $marker,
                    "runtime $name: $mode keeps the read, body marker standing" )
                  or diag "code=$code body=" . substr( $body, 0, 160 );
            }
            my $before = $s->{count}->('coded.runs');
            my ( $code, $body ) = $ask->( $a, path => '/rt-coded' );
            ok( $code == 200 && $s->{count}->('coded.runs') > $before,
                "runtime coded alias: $mode rendering is the named residual, the saved CODE runs" )
              or diag "code=$code count=" . $s->{count}->('coded.runs') . "/$before";
        };
        $judge_reads->( 'normal mode', $normal );

        my $ro_app = $s->{app}->(1);
        for my $cell (@gated) {
            my ( $name, $args, $counter ) = @{$cell};
            my $before = defined $counter ? $s->{count}->($counter) : 0;
            my ( $code, $body ) = $ask->( $ro_app, @{$args} );
            ok( $code == 403 && $body =~ /read-only no-editor/i
                  && ( !defined $counter || $s->{count}->($counter) == $before ),
                "runtime $name: read-only refuses by name and nothing acts" )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        {
            my ( $code, $body ) = $ask->( $ro_app, path => '/rt-missing' );
            # A gate before routing may answer the named 403
            # instead of the router 404 (Ruth, as the PSGI
            # missing page); the pin is no blank template.
            ok( ( $code == 404
                    || ( $code == 403 && $body =~ /read-only no-editor/i ) )
                  && $body !~ /instruction-form/,
                'runtime missing alias: read-only 404s or refuses by name, no blank template' )
              or diag "code=$code body=" . substr( $body, 0, 160 );
            my $standing = _bytes( $s->{store}->page_file('editable') );
            ( $code, $body ) = $ask->( $ro_app, path => '/rt-edit', method => 'POST',
                body => 'mode=render&instruction=' . uri_escape(
                    "TITLE: Editable\n${sep}BOOKMARK: editable\n${sep}HTML: hostile-546\n" ) );
            ok( $code == 403 && $body =~ /read-only no-editor/i
                  && ( _bytes( $s->{store}->page_file('editable') ) // '' )
                    eq ( $standing // '' ),
                'runtime editor alias POST: read-only refuses by name, the bytes stand' )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        for my $cell (@tokens) {
            my ( $name, $counter, $args ) = @{$cell};
            my $before = $s->{count}->($counter);
            my ( $code, $body ) = $ask->( $ro_app, @{$args} );
            ok( $code == 403 && $body =~ /read-only no-editor/i
                  && $s->{count}->($counter) == $before,
                "runtime $name: read-only refuses by name, nothing runs" )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        $judge_reads->( 'read-only', $ro_app );

        # The helper tier at this seam: a session, never
        # the operator. Gated surfaces refuse in read-only
        # exactly as they refuse the operator; reads stay.
        $s->{auth}->add_user(
            username => 'rt-helper', password => 'rt-password-546' );
        my $session = $s->{sessions}->create(
            username => 'rt-helper', role => 'helper',
            remote_addr => '203.0.113.7' );
        my %helper = (
            remote_addr => '203.0.113.7',
            headers => { host => 'helper.example:7890',
                cookie => 'dashboard_session=' . $session->{session_id} } );
        my @helper_gated = (
            [ 'action', [ path => '/app/acted/action/go', method => 'POST', body => '' ],
                'action.runs' ],
            [ 'editor', [ path => '/app/editable/edit' ], undef ],
            [ 'source', [ path => '/app/editable/source' ], undef ],
            [ 'skill ajax', [ path => '/ajax/route-skill/bar' ], 'skill.runs' ],
        );
        $normal = $s->{app}->(0);
        for my $cell (@helper_gated) {
            my ( $name, $args, $counter ) = @{$cell};
            my $before = defined $counter ? $s->{count}->($counter) : 0;
            my ( $code, $body ) =
              _attempt( sub { $request_as->( $normal, %helper, @{$args} ) } );
            ok( $code == 200
                  && ( !defined $counter || $s->{count}->($counter) == $before + 1 ),
                "helper $name, control: a session acts in normal mode" )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        $ro_app = $s->{app}->(1);
        for my $cell (@helper_gated) {
            my ( $name, $args, $counter ) = @{$cell};
            my $before = defined $counter ? $s->{count}->($counter) : 0;
            my ( $code, $body ) =
              _attempt( sub { $request_as->( $ro_app, %helper, @{$args} ) } );
            ok( $code == 403 && $body =~ /read-only no-editor/i
                  && ( !defined $counter || $s->{count}->($counter) == $before ),
                "helper $name: read-only refuses a session by name and nothing acts" )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        for my $cell (
            [ 'welcome', '/app/welcome', qr/welcome body/ ],
            [ 'status', '/system/status', qr/"status"\s*:/ ],
          )
        {
            my ( $name, $path, $marker ) = @{$cell};
            my ( $code, $body ) =
              _attempt( sub { $request_as->( $ro_app, %helper, path => $path ) } );
            ok( $code == 200 && $body =~ $marker,
                "helper $name: read-only keeps the read" )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        {
            my $before = $s->{count}->('coded.runs');
            my ( $code, $body ) =
              _attempt( sub { $request_as->( $ro_app, %helper, path => '/app/coded' ) } );
            ok( $code == 200 && $s->{count}->('coded.runs') > $before,
                'helper coded page: read-only rendering is the named residual for a session too' )
              or diag "code=$code count=" . $s->{count}->('coded.runs') . "/$before";
        }

        # SSL proxied: loopback stops being the operator.
        # Unauthenticated is the login challenge even for a
        # read, the login cookie stands Secure, and the
        # session it mints is gated in read-only beside a
        # normal control that acts.
        {
            local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED} = 1;
            $s->{auth}->add_user(
                username => 'ssl-helper', password => 'ssl-password-546' );
            my $a = $s->{app}->(0);
            for my $cell (
                [ 'ajax', [ path => '/ajax/probe.txt', query => 'type=text' ] ],
                [ 'welcome', [ path => '/app/welcome' ] ],
              )
            {
                my ( $name, $args ) = @{$cell};
                my $before = $s->{count}->('ajax.runs');
                my ( $code, $body ) = $ask->( $a, @{$args} );
                ok( $code == 401 && $body =~ /username/i
                      && $s->{count}->('ajax.runs') == $before,
                    "ssl proxied unauthenticated $name: loopback draws the login challenge, nothing runs" )
                  or diag "code=$code body=" . substr( $body, 0, 160 );
            }
            my ( $lcode, $lbody, undef, $lheaders ) = $request_as->( $a, %local_caller,
                path => '/login', method => 'POST',
                body => 'username=ssl-helper&password=ssl-password-546'
                  . '&redirect_to=/app/welcome' );
            my $set_cookie = $lheaders->{'Set-Cookie'} // '';
            my ($cookie) = $set_cookie =~ /\A([^;]+)/;
            ok( $lcode == 302 && ( $lheaders->{Location} // '' ) eq '/app/welcome'
                  && $set_cookie =~ /HttpOnly/ && $set_cookie =~ /SameSite=Strict/
                  && $set_cookie =~ /;\s*Secure\b/ && $cookie,
                'ssl proxied login: 302 to the target, the session cookie HttpOnly, Strict and Secure' )
              or diag "code=$lcode cookie=$set_cookie";
            my %ssl = ( remote_addr => '127.0.0.1',
                headers => { host => '127.0.0.1', cookie => $cookie // '' } );
            my $before = $s->{count}->('ajax.runs');
            my ( $code, $body ) = _attempt( sub {
                $request_as->( $a, %ssl, path => '/ajax/probe.txt', query => 'type=text' ) } );
            ok( $code == 200 && $s->{count}->('ajax.runs') == $before + 1,
                'ssl proxied ajax, control: the session acts in normal mode' )
              or diag "code=$code body=" . substr( $body, 0, 160 );
            my $ro = $s->{app}->(1);
            for my $cell (
                [ 'ajax', [ path => '/ajax/probe.txt', query => 'type=text' ], 'ajax.runs' ],
                [ 'action', [ path => '/app/acted/action/go', method => 'POST', body => '' ],
                    'action.runs' ],
              )
            {
                my ( $name, $args, $counter ) = @{$cell};
                my $cell_before = $s->{count}->($counter);
                my ( $rcode, $rbody ) =
                  _attempt( sub { $request_as->( $ro, %ssl, @{$args} ) } );
                ok( $rcode == 403 && $rbody =~ /read-only no-editor/i
                      && $s->{count}->($counter) == $cell_before,
                    "ssl proxied $name: read-only refuses the session by name" )
                  or diag "code=$rcode body=" . substr( $rbody, 0, 160 );
            }
            ( $code, $body ) =
              _attempt( sub { $request_as->( $ro, %ssl, path => '/app/welcome' ) } );
            ok( $code == 200 && $body =~ /welcome body/,
                'ssl proxied welcome: read-only keeps the read for the session' )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        chdir $home or die "chdir $home: $!";
    }
}

# Unconfirmed reuse (Ryan's ruling): a listener whose
# record carries no config_root - legacy state written
# before the field, a foreground serve that wrote no
# state, or title discovery over another runtime -
# passes refuse_mismatched_config_listener (undefined
# is not different) and satisfies the reuse request, so
# the CLI preflight lets an explicit --no-editor or
# --editor save its marker and report success against
# a listener nobody proved reads that scope. An
# explicit choice may only reuse a listener confirmed
# to stand under this config directory: unconfirmed
# dies loudly before the marker save, with no success
# JSON. No flag asks for no choice, so plain reuse of
# the same listener still works. A record carrying
# config_root alone is still not confirmed for an
# explicit choice: the marker is keyed by project root,
# so a config directory names no project, and legacy
# config-only state is project-unconfirmed and refuses
# the same way. The confirmed same-project guard stands
# in the next block, where the product writes the state
# itself, so no state key is prescribed here.
# Driven through the real CLI, port held by this
# process, as the marker-order cells above; the
# housekeeper is disabled so a successful reuse spawns
# no collector. The marker is judged by behaviour,
# never by schema keys: --no-editor over no repo value
# must leave read-only off, and --editor over a repo
# true must leave read-only on, if nothing was saved.
{
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
    ) or die "listen: $!";
    my $port = $sock->sockport;
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $serve = sub {
        my (%case) = @_;
        my $fresh = tempdir( CLEANUP => 1 );
        my $configs = File::Spec->catdir( $fresh, 'configs' );
        my $proj    = File::Spec->catdir( $fresh, 'proj' );
        make_path( $configs, File::Spec->catdir( $proj, '.git' ) );
        _wfile( File::Spec->catfile( $configs, 'config.json' ),
            qq|{"collectors":[{"name":"housekeeper","disable":1}]}\n|, 0644 );
        _wfile( File::Spec->catfile( $proj, '.developer-dashboard.json' ),
            qq|{"web":{"no_editor":true}}\n|, 0644 )
          if $case{repo_true};
        local $ENV{HOME} = $fresh;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $configs;
        delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
        my $fpaths  = Developer::Dashboard::PathRegistry->new( home => $fresh );
        my $ffiles  = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
        my $fconfig = Developer::Dashboard::Config->new(
            files => $ffiles, paths => $fpaths, repo_root => $proj );
        my $fmanager = Developer::Dashboard::RuntimeManager->new(
            app_builder => sub { die "app_builder must not be reached\n" },
            config => $fconfig, files => $ffiles, paths => $fpaths,
            runner => Developer::Dashboard::CollectorRunner->new(
                collectors => Developer::Dashboard::Collector->new( paths => $fpaths ),
                config => $fconfig, files => $ffiles, paths => $fpaths ),
        );
        my %state = ( host => '127.0.0.1', port => $port, workers => 1,
            ssl => 0, status => 'running', pid => $$,
            _identity_fields( $fmanager, $$ ) );
        $state{config_root} = $fpaths->config_root if $case{config_only};
        $fmanager->_write_web_state( \%state );
        $ffiles->write( 'web_pid', "$$\n" );
        chdir $proj or die "chdir $proj: $!";
        my $seen = $fmanager->running_web;
        my ( $out, $err, $exit ) = _bounded_capture {
            system( $^X,
                '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
                '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
                '-I' . File::Spec->catdir( $repo, 'lib' ),
                File::Spec->catfile( $repo, 'bin', 'd2' ),
                'serve', @{ $case{flags} || [] },
                '--workers', 1, '--port', $port, '--host', '127.0.0.1' );
        };
        my $after = $fconfig->web_settings->{no_editor};
        chdir $home or die "chdir $home: $!";
        return ( $seen, $out, $err, $exit, $after );
    };

    my ( $seen, $out, $err, $exit, $after ) =
      $serve->( flags => ['--no-editor'] );
    ok( $seen && $seen->{pid} == $$ && !defined $seen->{config_root},
        'unconfirmed premise: the standing listener records no config directory' );
    ok( $exit != 0 && "$out$err" =~ /its config directory is unconfirmed/
          && $out !~ /"pid"\s*:/,
        'explicit --no-editor over an unconfirmed listener dies loudly, no success JSON' )
      or diag "exit=$exit out=$out err=$err";
    is( $after, 0,
        'refused unconfirmed --no-editor: no explicit choice was committed' );

    ( undef, $out, $err, $exit, $after ) =
      $serve->( flags => ['--editor'], repo_true => 1 );
    ok( $exit != 0 && "$out$err" =~ /its config directory is unconfirmed/
          && $out !~ /"pid"\s*:/,
        'explicit --editor over an unconfirmed listener dies loudly, no success JSON' )
      or diag "exit=$exit out=$out err=$err";
    is( $after, 1,
        'refused unconfirmed --editor: the repo read-only stands, nothing committed' );

    ( undef, $out, $err, $exit, $after ) = $serve->();
    ok( $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/ && $after == 0,
        'guard: no explicit flag still reuses the unconfirmed listener' )
      or diag "exit=$exit out=$out err=$err after=$after";

    ( undef, $out, $err, $exit, $after ) =
      $serve->( flags => ['--no-editor'], config_only => 1 );
    ok( $exit != 0
          && "$out$err" =~ /another or an unconfirmed project scope/
          && $out !~ /"pid"\s*:/,
        'explicit --no-editor over config-only, project-unconfirmed state dies loudly, no success JSON' )
      or diag "exit=$exit out=$out err=$err";
    is( $after, 0,
        'refused config-only --no-editor: no explicit choice was committed' );
    close $sock;
}

# Same config root, different project: the explicit
# marker is keyed by project root in the shared config
# file, but the reuse preflight judges config_root
# alone and the state written at start records no
# project identity. Project B sharing HOME and
# DEVELOPER_DASHBOARD_CONFIGS with the standing
# listener for project A (repo false, editable) can
# therefore save B's own --no-editor marker and report
# success while A stays editable: the listener never
# reads B's choice. Schema-free: the product writes
# the state for A through its own start_web, at the
# established seams (contention block above: both
# background commands, both spawns, listener
# enumeration and address map, the accepting probe,
# the websocket port), so whichever branch this
# platform takes and whatever identity a fix records,
# it is the product's own record that is judged. The
# spawned pid is this process, which really holds the
# socket, so running_web's first arm (live pid file,
# running state) discovers it in the real CLI exactly
# as the fixtures above; the process table is narrowed
# to nobody for the start alone, as the stale-state
# cell narrows it, so a parallel serve on the proof
# machine can never stand in for the absent listener.
# Cwd, repo root and .git all name A at start and the
# caller at the CLI, so any honest identity agrees.
# No plain-reuse cell for B: a recorded different
# config directory already refuses with no flag, so
# whether a recorded different project does the same
# or only refuses an explicit choice is the fix's
# ruling to make, not a behaviour this pin prescribes.
# The plain controls above carry no recorded project
# and no explicit flag, so they stand either way.
{
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
    ) or die "listen: $!";
    my $port = $sock->sockport;
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $fresh   = tempdir( CLEANUP => 1 );
    my $configs = File::Spec->catdir( $fresh, 'configs' );
    my $proj_a  = File::Spec->catdir( $fresh, 'proj-a' );
    my $proj_b  = File::Spec->catdir( $fresh, 'proj-b' );
    make_path( $configs, File::Spec->catdir( $proj_a, '.git' ),
        File::Spec->catdir( $proj_b, '.git' ) );
    _wfile( File::Spec->catfile( $configs, 'config.json' ),
        qq|{"collectors":[{"name":"housekeeper","disable":1}]}\n|, 0644 );
    _wfile( File::Spec->catfile( $proj_a, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":false}}\n|, 0644 );
    local $ENV{HOME} = $fresh;
    local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $configs;
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my $choice = sub {
        my ($proj) = @_;
        chdir $proj or die "chdir $proj: $!";
        return Developer::Dashboard::Config->new(
            files => $ffiles, paths => $fpaths, repo_root => $proj )
          ->web_settings->{no_editor};
    };
    my $fconfig = Developer::Dashboard::Config->new(
        files => $ffiles, paths => $fpaths, repo_root => $proj_a );
    my $fmanager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app_builder must not be reached\n" },
        config => $fconfig, files => $ffiles, paths => $fpaths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $fpaths ),
            config => $fconfig, files => $ffiles, paths => $fpaths ),
    );
    chdir $proj_a or die "chdir $proj_a: $!";
    my ( $started, $start_error );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_ps_processes =
          sub { return () };
        local *Developer::Dashboard::RuntimeManager::_windows_background_web_command =
          sub { return ('perl.exe') };
        local *Developer::Dashboard::RuntimeManager::_background_web_command =
          sub { return ('perl') };
        local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
          sub { return $$ };
        local *Developer::Dashboard::GoRoutine::spawn = sub { return $$ };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
          sub { return ($$) };
        local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
          sub { return { $$ => ['127.0.0.1'] } };
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_configured_websocket_port =
          sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
          sub { return 1 };
        $started = eval {
            $fmanager->start_web( host => '127.0.0.1', port => $port,
                workers => 1, ssl => 0 );
        };
        $start_error = $@ // '';
    }
    my $seen = $fmanager->running_web;
    ok( defined $started && $started == $$ && $seen && $seen->{pid} == $$
          && defined $seen->{config_root}
          && $seen->{config_root} eq $fpaths->config_root
          && $choice->($proj_a) == 0 && $choice->($proj_b) == 0,
        'project premise: product-written listener for editable A, shared config root, B has no choice' )
      or diag "started=" . ( $started // 'undef' ) . " error=$start_error";
    my $serve = sub {
        my ( $proj, $flag ) = @_;
        $flag ||= '--no-editor';
        chdir $proj or die "chdir $proj: $!";
        my ( $out, $err, $exit ) = _bounded_capture {
            system( $^X,
                '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
                '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
                '-I' . File::Spec->catdir( $repo, 'lib' ),
                File::Spec->catfile( $repo, 'bin', 'd2' ),
                'serve', $flag,
                '--workers', 1, '--port', $port, '--host', '127.0.0.1' );
        };
        return ( $out, $err, $exit );
    };
    my ( $out, $err, $exit ) = $serve->($proj_b);
    ok( $exit != 0
          && "$out$err" =~ /project|scope|config|unconfirmed|cannot confirm/i
          && $out !~ /"pid"\s*:/,
        'explicit --no-editor from another project under the same config root dies loudly, no success JSON' )
      or diag "exit=$exit out=$out err=$err";
    ok( $choice->($proj_b) == 0 && $choice->($proj_a) == 0,
        'refused other-project --no-editor: nothing committed for B, A untouched' );
    ( $out, $err, $exit ) = $serve->($proj_a);
    ok( $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/ && $choice->($proj_a) == 1,
        'guard: the listener own project still takes explicit --no-editor and it lands' )
      or diag "exit=$exit out=$out err=$err";
    # Same project through a symlink is the same project:
    # identity is canonical/stat, never the spelling, so
    # an explicit choice from the linked path reuses and
    # lands on the one root.
  SKIP: {
        my $link = File::Spec->catdir( $fresh, 'proj-a-link' );
        skip 'symlinks unavailable', 1 if !eval { symlink $proj_a, $link; 1 } || !-d $link;
        ( $out, $err, $exit ) = $serve->( $link, '--editor' );
        ok( $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/ && $choice->($proj_a) == 0,
            'guard: explicit choice through a symlinked project path reuses and lands' )
          or diag "exit=$exit out=$out err=$err";
    }
    chdir $home or die "chdir $home: $!";
    close $sock;
}

# The explicit choice is confined to its project
# (Ryan's ruling): the home marker stands unconditional
# today, so an --editor saved in one project flips a
# second project whose repo says read-only, under the
# same HOME with no environment config root. The home
# file keys the choice by root - behaviour only here,
# no schema keys prescribed. Each project carries its
# own .git, project layer and repo value, and every
# save and read stands in that project, so whichever
# root the key names, the projects differ in it. A
# project with no choice of its own keeps its repo
# value, and a layer carrying an explicit marker is
# still a spoof, never provenance.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fresh  = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $fresh;
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my $project = sub {
        my ( $name, $repo_no_editor ) = @_;
        my $proj = File::Spec->catdir( $fresh, $name );
        make_path( File::Spec->catdir( $proj, '.git' ),
            File::Spec->catdir( $proj, '.developer-dashboard' ) );
        _wfile( File::Spec->catfile( $proj, '.developer-dashboard.json' ),
            '{"web":{"no_editor":' . ( $repo_no_editor ? 'true' : 'false' ) . "}}\n",
            0644 );
        return $proj;
    };
    my $in = sub {
        my ( $proj, $code ) = @_;
        chdir $proj or die "chdir $proj: $!";
        my $cfg = Developer::Dashboard::Config->new(
            files => $ffiles, paths => $fpaths, repo_root => $proj );
        my $value = $code->($cfg);
        chdir $home or die "chdir $home: $!";
        return $value;
    };
    my $choice = sub { $in->( $_[0], sub { $_[0]->web_settings->{no_editor} } ) };
    my $save = sub {
        my ( $proj, $no_editor ) = @_;
        $in->( $proj, sub { $_[0]->save_global_web_settings( no_editor => $no_editor ) } );
    };
    my $one   = $project->( 'proj-one',   1 );
    my $two   = $project->( 'proj-two',   1 );
    my $three = $project->( 'proj-three', 1 );
    my $four  = $project->( 'proj-four',  0 );
    ok( $choice->($one) == 1 && $choice->($two) == 1,
        'confinement premise: both repos say read-only, no operator choice yet' );
    $save->( $one, 0 );
    is( $choice->($one), 0,
        'explicit --editor beats its own project repo true' );
    is( $choice->($two), 1,
        'one project --editor never flips another project read-only' );
    $save->( $two, 0 );
    is( $choice->($two), 0,
        'the second project takes its own explicit --editor' );
    $save->( $two, 1 );
    is( $choice->($two), 1,
        'the second project takes its own explicit --no-editor' );
    is( $choice->($one), 0,
        'the second project --no-editor never flips the first back' );
    is( $choice->($four), 0,
        'a project with no choice of its own keeps its repo false' );
    # Spoofs, beside keyed choices for other roots: a
    # layer marker neither cancels the standing choice
    # for its own project nor invents one where the
    # operator never chose.
    _wfile( File::Spec->catfile( $two, '.developer-dashboard', 'config', 'config.json' ),
        qq|{"web":{"no_editor":0,"no_editor_explicit":1}}\n|, 0644 );
    is( $choice->($two), 1,
        'a project layer marker cannot cancel that project operator choice' );
    _wfile( File::Spec->catfile( $three, '.developer-dashboard', 'config', 'config.json' ),
        qq|{"web":{"no_editor":0,"no_editor_explicit":1}}\n|, 0644 );
    is( $choice->($three), 1,
        'a project layer marker invents no choice: the repo true stands' );
}

# Skill Dashboard.pm routes (Ryan's ruling): DancerApp
# loads each skill lib/Dashboard.pm into the shared app
# ahead of the fallback, and its before-request hook
# authorises only - no no_editor anywhere. A skill GET
# runs arbitrary Perl exactly as a POST does, so no
# mutation-only line can be drawn: every
# skill-registered route is refused in read-only, with
# the standing wording and no side effect, while normal
# mode runs them and core reads stay reads. Every method
# a skill can register stands here, not only GET and POST:
# PUT, DELETE and PATCH on the same route, and HEAD on a
# GET-only route, where the handler still runs and only
# the body is dropped, so HEAD is judged by status and
# counter alone. The real
# DancerApp over the real backend, the t/76 fixture
# shape; read-only is flipped live under the built app,
# as the socket cells flip it, so a choice captured at
# startup cannot pass.
{
    chdir $home or die "chdir $home: $!";
    require Developer::Dashboard::Web::DancerApp;
    require HTTP::Request::Common;
    require Local::PSGITest;
    require HTTP::Request;
    # The opt-in stands set for the whole matrix: the
    # atoken control needs it, and every token refusal is
    # due with it set, never without.
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    # Two builds, because one cannot judge both halves: a
    # skill catch-all masks every fallback-only core route
    # (GET /login, /skill/*, custom routes, /action), so
    # the core matrix runs on an app built before any
    # Dashboard.pm stands, and the skill cells on a fresh
    # app built after it is written. The matrix principle:
    # wiring and divergence at this entry, never a re-run
    # of the shape table above - one anchor per route and
    # method the Dancer table registers or falls back for,
    # the counter beside it wherever code can run. Auth is
    # the named exception (RULING DEFAULT, for Ryan):
    # login and logout answer identically in both modes,
    # because a read-only dashboard nobody can sign in to
    # is not read-only, it is off. HEAD /logout must leave
    # the user and the session standing - a safe method
    # that deletes a one-shot account is the defect, red
    # today; 405 or a 302 without deletion both pass.
    # The api-key header at this entry and a skill
    # shadowing /login itself are named unjudged: the key
    # tier stands at the App seam above, and shadowing a
    # built-in is a product question, not this gate.
    my $sep = ':' . ( '-' x 80 ) . ":\n";
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'public', 'css', 'probe546.css' ),
        "/*probe546css*/\n", 0644 );
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'public', 'others', 'probe546.txt' ),
        "probe546-others\n", 0644 );
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'fwd-welcome' ),
        "/app/welcome\n", 0644 );
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'fwd-ext' ),
        "https://example.invalid/x\n", 0644 );
    my $route_skill = File::Spec->catdir( $paths->skills_root, 'route-skill' );
    _wfile( File::Spec->catfile( $route_skill, 'dashboards', 'public', 'js', 'probe.js' ),
        "var route546probe=1;\n", 0644 );
    _wfile( File::Spec->catfile( $route_skill, 'dashboards', 'coded546' ),
        "TITLE: C546\n${sep}BOOKMARK: coded546\n${sep}HTML: SKPSGI\n${sep}CODE1: "
          . _counter_code( 'sk-psgi.runs', 'SK_PSGI_RAN' ), 0644 );
    $auth->add_user( username => 'psgi-helper', password => 'psgi-password-546' );
    my $baseline = '/issue546-no-builtin-here';
    my $psgi;
    my $ask = sub {
        my ( $method, $path, %opts ) = @_;
        $path = '/issue546-skill-route' if !defined $path;
        my $request = HTTP::Request->new(
            $method => ( $opts{base} // 'http://127.0.0.1' ) . $path );
        if ( defined $opts{body} ) {
            $request->header( 'Content-Type' => 'application/x-www-form-urlencoded' );
            $request->content( $opts{body} );
        }
        $request->header( $_ => $opts{headers}{$_} )
          for keys %{ $opts{headers} || {} };
        my $res = Local::PSGITest::request( $psgi, $request );
        return ( $res->code, $res->content // '', $res->headers );
    };
    my $build = sub {
        $psgi = Developer::Dashboard::Web::DancerApp->build_psgi_app(
            app => _app($config), paths => $paths );
    };
    my $C = uri_escape($page_token);
    my $H = uri_escape($html_token);
    my $L = uri_escape($token);
    # Name, method, path, body, counter, normal code,
    # normal marker. The singleton kill itself is proven
    # direct below; here the wiring and the answer stand.
    my @gated = (
        [ 'blank editor', 'GET', '/', undef, undef, 200, qr/instruction-form/ ],
        [ 'root instruction POST', 'POST', '/',
            'mode=render&instruction=' . uri_escape(
                "TITLE: IP\n${sep}BOOKMARK: instructed-psgi\n${sep}HTML: ip-546-body\n${sep}CODE1: "
                  . _counter_code( 'instruction.runs', 'INSTR_RAN' ) ),
            'instruction.runs', 200, qr/ip-546-body/ ],
        [ 'saved ajax GET', 'GET', '/ajax/probe.txt?type=text', undef,
            'ajax.runs', 200, qr/AJAX_RAN/ ],
        [ 'saved ajax POST', 'POST', '/ajax/probe.txt', 'type=text',
            'ajax.runs', 200, qr/AJAX_RAN/ ],
        [ 'skill ajax', 'GET', '/ajax/route-skill/bar', undef,
            'skill.runs', 200, qr/SKILL_RAN/ ],
        [ 'custom skill ajax, the fallback', 'GET', '/v1/route-skill/bar', undef,
            'skill.runs', 200, qr/SKILL_RAN/ ],
        [ 'skill coded page GET', 'GET', '/skill/route-skill/coded546', undef,
            'sk-psgi.runs', 200, qr/SKPSGI/ ],
        [ 'skill coded page POST', 'POST', '/skill/route-skill/coded546', 'x=1',
            'sk-psgi.runs', 200, qr/SKPSGI/ ],
        [ 'skill page by the app spelling', 'GET', '/app/route-skill/index', undef,
            undef, 200, qr/Skill Index/ ],
        [ 'editor GET', 'GET', '/app/editable/edit', undef, undef, 200, qr/instruction-form/ ],
        [ 'source GET', 'GET', '/app/editable/source', undef, undef, 200, qr/edited-546-body/ ],
        [ 'source POST, the fallback ignoring the method', 'POST',
            '/app/editable/source', 'x=1', undef, 200, qr/edited-546-body/ ],
        [ 'editor HEAD', 'HEAD', '/app/editable/edit', undef, undef, 200, qr/\A\z/ ],
        [ 'page action POST', 'POST', '/app/acted/action/go', '',
            'action.runs', 200, qr/ACTION_RAN/ ],
        [ 'transient action atoken', 'POST', '/action?atoken=' . uri_escape($atoken),
            '', undef, 200, qr/dashboards/ ],
        [ 'singleton stop GET', 'GET', '/ajax/singleton/stop?singleton=PROBE', undef,
            undef, 204, qr/\A\z/ ],
        [ 'singleton stop POST', 'POST', '/ajax/singleton/stop', 'singleton=PROBE',
            undef, 204, qr/\A\z/ ],
    );
    my @tokens = (
        [ 'CODE page token at the root', 'page-token.runs', 'GET',
            "/?mode=render&token=$C", undef ],
        [ 'legacy ajax token', 'token.runs', 'GET', "/ajax?type=text&token=$L", undef ],
        [ 'CODE page token in the root body', 'page-token.runs', 'POST', '/',
            "mode=render&token=$C" ],
        [ 'legacy token in the ajax body', 'token.runs', 'POST', '/ajax',
            "type=text&token=$L" ],
        # 404 today, the page loaded behind a missing
        # action: the named answer is the whole pin.
        [ 'CODE page token in the action body', 'page-token.runs', 'POST', '/action',
            "id=x&token=$C" ],
        [ 'forward to the root carrying a CODE token', 'page-token.runs', 'GET',
            "/app/fwd-root?token=$C", undef ],
        [ 'forward to ajax carrying a token', 'token.runs', 'GET',
            "/app/fwd-ajax?token=$L", undef ],
    );
    # Name, method, path, body, code, marker, and where
    # the answer is a header, the header and its value.
    my @reads = (
        [ 'status', 'GET', '/system/status', undef, 200, qr/"status"\s*:/ ],
        [ 'marked', 'GET', '/marked.min.js', undef, 200, qr/window\.marked/ ],
        [ 'tiff', 'GET', '/tiff.min.js', undef, 200, qr/window\.Tiff/ ],
        [ 'loading image', 'GET', '/loading.webp', undef, 200, qr/\A\z/,
            'Content-Type', qr{\Aimage/webp\z} ],
        [ 'favicon', 'GET', '/favicon.ico', undef, 200, qr/./s,
            'Content-Type', qr{\Aimage/x-icon\z} ],
        [ 'jquery', 'GET', '/js/jquery.js', undef, 200, qr/jQuery/ ],
        [ 'websocket script', 'GET', '/js/websocket.js', undef, 200, qr/D2WS/ ],
        [ 'saved css', 'GET', '/css/probe546.css', undef, 200, qr/probe546css/ ],
        [ 'saved others', 'GET', '/others/probe546.txt', undef, 200, qr/probe546-others/ ],
        [ 'skill static js', 'GET', '/js/route-skill/probe.js', undef, 200, qr/route546probe/ ],
        [ 'saved page', 'GET', '/app/welcome', undef, 200, qr/welcome body/ ],
        [ 'saved page POST, the fallback', 'POST', '/app/welcome', 'x=1', 200, qr/welcome body/ ],
        [ 'forward to a saved page', 'GET', '/app/fwd-welcome', undef, 200, qr/welcome body/ ],
        [ 'apps redirect', 'GET', '/apps', undef, 302, qr/Redirecting/,
            'Location', qr{\A/app/index\z} ],
        [ 'login for the operator', 'GET', '/login', undef, 302, qr/Redirecting/,
            'Location', qr{\A/\z} ],
        [ 'external forward', 'GET', '/app/fwd-ext', undef, 302, qr/Redirecting/,
            'Location', qr{\Ahttps://example\.invalid/x\z} ],
        [ 'logout with no cookie', 'GET', '/logout', undef, 302, qr/Redirecting/,
            'Set-Cookie', qr/dashboard_session=;.*Max-Age=0/ ],
        [ 'ajax DELETE', 'DELETE', '/ajax/probe.txt', undef, '404|405', qr/./s, undef, undef, 1 ],
        [ 'ajax HEAD', 'HEAD', '/ajax/probe.txt', undef, '404|405', qr/\A\z/, undef, undef, 1 ],
        [ 'page action GET', 'GET', '/app/acted/action/go', undef, 404, qr/not found/i, undef, undef, 1 ],
        [ 'the unbuilt baseline', 'GET', $baseline, undef, 404, qr/not found/i ],
    );
    my $judge_reads = sub {
        my ($mode) = @_;
        for my $cell (@reads) {
            my ( $name, $method, $path, $body, $want, $marker, $header, $value, $gateable ) = @{$cell};
            my $before = _count('ajax.runs');
            my ( $code, $answer, $headers ) = _attempt( sub {
                $ask->( $method, $path, defined $body ? ( body => $body ) : () ) } );
            # A gate before routing may honestly answer a
            # gated surface with the named read-only 403
            # instead of the router's 404/405 (Ruth); HEAD
            # carries no body to name it in. Normal mode
            # and true reads keep their exact answers.
            my $gated_answer = $gateable && $mode eq 'read-only' && $code == 403
              && ( $method eq 'HEAD' ? $answer eq '' : $answer =~ /read-only no-editor/i );
            ok( ( $gated_answer
                    || ( $code =~ /\A(?:$want)\z/ && $answer =~ $marker
                      && ( !defined $header
                        || ( $headers && ( $headers->header($header) // '' ) =~ $value ) ) ) )
                  && _count('ajax.runs') == $before,
                "Dancer entry $name: $mode answers $want or the named gate itself, nothing executes" )
              or diag "code=$code body=" . substr( $answer, 0, 160 )
              . ( defined $header
                ? " $header=" . ( $headers ? ( $headers->header($header) // 'none' ) : 'none' )
                : '' );
        }
        my $before = _count('coded.runs');
        my ( $code, $body ) = _attempt( sub { $ask->( 'GET', '/app/coded' ) } );
        ok( $code == 200 && _count('coded.runs') > $before,
            "Dancer entry coded page: $mode rendering is the named residual, the saved CODE runs" )
          or diag "code=$code count=" . _count('coded.runs') . "/$before";
    };
    my $judge_tokens = sub {
        my ( $mode, $refused ) = @_;
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        for my $cell (@tokens) {
            my ( $name, $counter, $method, $path, $body ) = @{$cell};
            my $before = _count($counter);
            my ( $code, $answer ) = _attempt( sub {
                $ask->( $method, $path, defined $body ? ( body => $body ) : () ) } );
            ok( $refused->( $code, $answer ) && _count($counter) == $before,
                "Dancer entry, $name: $mode with the opt-in set refuses by name, nothing executes" )
              or diag "code=$code count=" . _count($counter) . "/$before body="
              . substr( $answer, 0, 160 );
        }
    };

    $config->save_global_web_settings( no_editor => 0 );
    $build->();
    for my $cell (@gated) {
        my ( $name, $method, $path, $body, $counter, $want, $marker ) = @{$cell};
        my $before = defined $counter ? _count($counter) : 0;
        my ( $code, $answer ) = _attempt( sub {
            $ask->( $method, $path, defined $body ? ( body => $body ) : () ) } );
        ok( $code == $want && $answer =~ $marker
              && ( !defined $counter || _count($counter) == $before + 1 ),
            "Dancer entry $name, control: normal mode answers $want and the target acts exactly once" )
          or diag "code=$code body=" . substr( $answer, 0, 160 );
    }
    {
        my ( $code, $body ) = $ask->( 'GET', '/app/no-such-546' );
        ok( $code == 200 && $body =~ /instruction-form/,
            'Dancer entry missing page, control: normal mode serves the blank template' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        ( $code, $body ) = $ask->( 'POST', '/app/editable/edit',
            body => 'mode=edit&instruction=' . uri_escape(
                "TITLE: Editable\n${sep}BOOKMARK: editable\n${sep}HTML: edited-546-body psgi-546\n" ) );
        ok( $code == 200
              && ( _bytes( $store->page_file('editable') ) // '' ) =~ /psgi-546/,
            'Dancer entry editor POST, control: normal mode saves' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }
    $judge_reads->('normal mode');
    $judge_tokens->( 'normal mode', sub { _transient_refusal( $_[0], $_[1] ) } );
    {
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        my ( $code, $body ) = $ask->( 'GET', "/?mode=render&token=$H" );
        ok( $code == 200 && $body =~ /html-only-transient/,
            'Dancer entry guard: an HTML-only token still renders in normal mode' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }
    # The cookie flow, a helper base the harness reads as
    # the remote address too: challenge, favicon outside
    # the gate, a bad login minting nothing, a good one,
    # and the session acting.
    my $helper_base = 'http://203.0.113.7';
    my $cookie;
    {
        my ( $code, $body ) = $ask->( 'GET', '/app/welcome', base => $helper_base );
        ok( $code == 401 && $body =~ /username/i,
            'Dancer helper with no cookie: the login challenge, form standing' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        ( $code, $body ) = $ask->( 'GET', '/favicon.ico', base => $helper_base );
        ok( $code == 200 && length $body,
            'Dancer helper favicon: outside the challenge, the icon itself' )
          or diag "code=$code len=" . length $body;
        my $headers;
        ( $code, $body, $headers ) = $ask->( 'POST', '/login', base => $helper_base,
            body => 'username=psgi-helper&password=wrong-546&redirect_to=/app/welcome' );
        ok( $code == 401 && !( $headers->header('Set-Cookie') // '' ),
            'Dancer bad login: 401 and no cookie minted' )
          or diag "code=$code cookie=" . ( $headers->header('Set-Cookie') // 'none' );
        ( $code, $body, $headers ) = $ask->( 'POST', '/login', base => $helper_base,
            body => 'username=psgi-helper&password=psgi-password-546&redirect_to=/app/welcome' );
        my $set_cookie = $headers->header('Set-Cookie') // '';
        ($cookie) = $set_cookie =~ /\A([^;]+)/;
        ok( $code == 302 && ( $headers->header('Location') // '' ) eq '/app/welcome'
              && $set_cookie =~ /HttpOnly/ && $set_cookie =~ /SameSite=Strict/ && $cookie,
            'Dancer login: 302 to the target, the cookie HttpOnly and Strict' )
          or diag "code=$code cookie=$set_cookie";
        my %session = ( base => $helper_base, headers => { Cookie => $cookie // '' } );
        ( $code, $body ) = $ask->( 'GET', '/app/welcome', %session );
        ok( $code == 200 && $body =~ /welcome body/,
            'Dancer session welcome, control: the read answers itself' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        my $before = _count('ajax.runs');
        ( $code, $body ) = $ask->( 'GET', '/ajax/probe.txt?type=text', %session );
        ok( $code == 200 && _count('ajax.runs') == $before + 1,
            'Dancer session ajax, control: normal mode executes once' )
          or diag "code=$code count=" . _count('ajax.runs') . "/$before";
        ( $code, $body ) = $ask->( 'GET', '/app/welcome', base => $helper_base,
            headers => { Cookie => 'dashboard_session=dead-546' } );
        ok( $code == 401, 'Dancer dead cookie: the challenge again, never the page' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }
    # Encoded PATH_INFO, CSRF and Host, and the cheap method
    # gaps, at this entry because only here does a path get
    # decoded at all: the harness decodes once as a real
    # server does, and the App unescapes the ajax, static and
    # page-id captures again, so probe%252etxt reaches
    # probe.txt and %2f rewrites the route shape outright.
    # Every cell below was probed live first. The executing
    # spellings must act exactly once in normal mode and be
    # the named refusal in read-only, so a gate that matches
    # only the plain path string reds; the double-encoded
    # slash in an editor path reaches no coded page today
    # (a missing-page template), and there only the read-only
    # half is pinned: no form, no counter, 403 or 404.
    # Static stays a read in both modes, encoded or not.
    # No real server stands here: the PSGI harness decodes
    # as the production parser does, and a live Starman
    # spelling check is a named residual.
    {
        my @encoded = (
            [ 'double-encoded dot, saved ajax', '/ajax/probe%252etxt?type=text', 'ajax.runs', qr/AJAX_RAN/ ],
            [ 'encoded slash, saved ajax', '/ajax%2fprobe.txt?type=text', 'ajax.runs', qr/AJAX_RAN/ ],
            [ 'double-encoded slash, skill ajax', '/ajax/route-skill%252fbar', 'skill.runs', qr/SKILL_RAN/ ],
            [ 'encoded letter, custom skill ajax', '/v1/route-skill/ba%72', 'skill.runs', qr/SKILL_RAN/ ],
            [ 'encoded slash, coded editor', '/app/coded%2fedit', 'coded.runs', qr/instruction-form/ ],
            [ 'encoded slash, coded source', '/app/coded%2fsource', 'coded.runs', qr/BOOKMARK: coded/ ],
            [ 'encoded digits, skill coded page', '/skill/route-skill/coded%35%34%36', 'sk-psgi.runs', qr/SKPSGI/ ],
        );
        $config->save_global_web_settings( no_editor => 0 );
        for my $cell (@encoded) {
            my ( $name, $path, $counter, $marker ) = @{$cell};
            my $before = _count($counter);
            my ( $code, $body ) = _attempt( sub { $ask->( 'GET', $path ) } );
            ok( ( $name =~ /double-encoded/
                    ? ( ( $code == 200 && $body =~ $marker && _count($counter) == $before + 1 )
                        || ( $code == 404 && _count($counter) == $before ) )
                    : $code == 200 && $body =~ $marker && _count($counter) == $before + 1 ),
                "encoded path, $name, control: normal acts once, or double-decode removed 404s with nothing run" )
              or diag "code=$code count=" . _count($counter) . "/$before"
              . ' body=' . substr( $body, 0, 160 );
        }
        my @method_reads = (
            [ 'POST status, the fallback', 'POST', '/system/status', 200, qr/"status"\s*:/ ],
            [ 'POST apps, the fallback', 'POST', '/apps', 302, qr/Redirecting/ ],
            [ 'POST saved css, the fallback', 'POST', '/css/probe546.css', 200, qr/probe546css/ ],
            [ 'double-encoded static css', 'GET', '/css/probe546%252ecss', 200, qr/probe546css/ ],
            [ 'HEAD status', 'HEAD', '/system/status', 200, qr/\A\z/ ],
        );
        my @method_refused = (
            [ 'GET action', 'GET', '/action' ],
            [ 'PUT saved ajax', 'PUT', '/ajax/probe.txt' ],
            [ 'DELETE saved ajax', 'DELETE', '/ajax/probe.txt' ],
            [ 'PATCH saved ajax', 'PATCH', '/ajax/probe.txt' ],
            [ 'HEAD root', 'HEAD', '/' ],
            [ 'PUT saved page', 'PUT', '/app/welcome' ],
        );
        my $judge_methods = sub {
            my ($mode) = @_;
            for my $cell (@method_reads) {
                my ( $name, $method, $path, $want, $marker ) = @{$cell};
                my $before = _count('ajax.runs');
                my ( $code, $body ) = _attempt( sub {
                    $ask->( $method, $path, $method eq 'POST' ? ( body => 'x=1' ) : () ) } );
                # POST fallbacks and HEAD status are not AC
                # reads (Ruth): in read-only a gate refusing
                # non-GET surfaces by name is honest, HEAD
                # carrying no body to name it in. GET reads
                # and normal mode keep their exact answers.
                ok( ( ( $name =~ /double-encoded/
                        ? ( ( $code == $want && $body =~ $marker ) || $code == 404 )
                        : $code == $want && $body =~ $marker )
                      || ( $mode eq 'read-only' && $method ne 'GET' && $code == 403
                        && ( $method eq 'HEAD' ? $body eq '' : $body =~ /read-only no-editor/i ) ) )
                      && _count('ajax.runs') == $before,
                    "method gap $name: $mode keeps the read, 404s double-encoded, or refuses non-GET by name read-only, nothing executes" )
                  or diag "code=$code body=" . substr( $body, 0, 160 );
            }
            for my $cell (@method_refused) {
                my ( $name, $method, $path ) = @{$cell};
                my $before = _count('ajax.runs');
                my ( $code, $body ) = _attempt( sub { $ask->( $method, $path ) } );
                # 404 and 405 are both defensible answers for
                # a method no route registers, and in
                # read-only a gate before routing may answer
                # the named 403 instead (Ruth; HEAD has no
                # body to name it in); the pin is that
                # nothing executes and no editor is served.
                ok( ( $code == 404 || $code == 405
                        || ( $mode eq 'read-only' && $code == 403
                          && ( $method eq 'HEAD' ? $body eq '' : $body =~ /read-only no-editor/i ) ) )
                      && _count('ajax.runs') == $before
                      && $body !~ /instruction-form|AJAX_RAN/,
                    "method gap $name: $mode answers 404, 405 or the named gate, nothing executes" )
                  or diag "code=$code body=" . substr( $body, 0, 160 );
            }
        };
        $judge_methods->('normal mode');

        # CSRF and Host wiring. Login and logout self-guard in
        # the App because their Dancer routes run through
        # _run_backend, past handle and authorisation, and
        # until a cell sends the headers, dropping
        # sec-fetch-site from _request_headers greens the whole
        # file, a foreign GET /logout deleting the one-shot
        # account included. Probed: cross-site fetch metadata
        # refuses every method, a foreign Origin or Referer
        # refuses the state-changing ones, and a foreign Host
        # on a loopback remote is never the admin (rebinding).
        # A foreign Origin alone on a GET is not pinned: a
        # browser that sends it cross-site also sends the
        # fetch metadata judged here, and a local client
        # forging it is the operator already.
        my @csrf = (
            [ 'cross-site GET saved ajax', 'GET', '/ajax/probe.txt?type=text',
                { 'Sec-Fetch-Site' => 'cross-site' }, undef ],
            [ 'same-site GET saved ajax', 'GET', '/ajax/probe.txt?type=text',
                { 'Sec-Fetch-Site' => 'same-site' }, undef ],
            [ 'foreign Origin POST saved ajax', 'POST', '/ajax/probe.txt',
                { Origin => 'https://evil.example' }, 'type=text' ],
            [ 'foreign Referer POST saved ajax', 'POST', '/ajax/probe.txt',
                { Referer => 'https://evil.example/x' }, 'type=text' ],
            [ 'opaque Origin POST saved ajax', 'POST', '/ajax/probe.txt',
                { Origin => 'null' }, 'type=text' ],
            [ 'cross-site GET saved page', 'GET', '/app/welcome',
                { 'Sec-Fetch-Site' => 'cross-site' }, undef ],
        );
        for my $cell (@csrf) {
            my ( $name, $method, $path, $headers, $body ) = @{$cell};
            my $before = _count('ajax.runs');
            my ( $code, $answer ) = _attempt( sub {
                $ask->( $method, $path, headers => $headers,
                    defined $body ? ( body => $body ) : () ) } );
            ok( $code == 403 && _count('ajax.runs') == $before
                  && $answer !~ /AJAX_RAN|welcome body/,
                "CSRF $name: refused, nothing executes and no page is served" )
              or diag "code=$code body=" . substr( $answer, 0, 160 );
        }
        for my $cell (
            [ 'same-origin GET saved ajax', 'GET', '/ajax/probe.txt?type=text',
                { 'Sec-Fetch-Site' => 'same-origin' }, undef ],
            [ 'own Origin POST saved ajax', 'POST', '/ajax/probe.txt',
                { Origin => 'http://127.0.0.1' }, 'type=text' ],
            [ 'own Referer POST saved ajax', 'POST', '/ajax/probe.txt',
                { Referer => 'http://127.0.0.1/app/welcome' }, 'type=text' ],
          )
        {
            my ( $name, $method, $path, $headers, $body ) = @{$cell};
            my $before = _count('ajax.runs');
            my ( $code, $answer ) = _attempt( sub {
                $ask->( $method, $path, headers => $headers,
                    defined $body ? ( body => $body ) : () ) } );
            ok( $code == 200 && _count('ajax.runs') == $before + 1,
                "CSRF guard $name: the own browser context still acts once" )
              or diag "code=$code body=" . substr( $answer, 0, 160 );
        }
        for my $path ( '/ajax/probe.txt?type=text', '/app/welcome', '/' ) {
            my $before = _count('ajax.runs');
            my ( $code, $body ) = _attempt( sub {
                $ask->( 'GET', $path, headers => { Host => 'evil.example' } ) } );
            ok( $code == 401 && _count('ajax.runs') == $before
                  && $body !~ /AJAX_RAN|welcome body|instruction-form/,
                "Host rebinding $path: a foreign Host on a loopback remote is never the admin" )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        # The _run_backend pair on their own one-shot user:
        # a foreign login mints nothing, and a foreign GET
        # /logout leaves the account and the session standing.
        $auth->add_user( username => 'csrf-helper', password => 'csrf-password-546' );
        my ( $fcode, $fbody, $fheaders ) = $ask->( 'POST', '/login', base => $helper_base,
            headers => { Origin => 'https://evil.example' },
            body => 'username=csrf-helper&password=csrf-password-546&redirect_to=/app/welcome' );
        ok( $fcode == 403 && !( $fheaders->header('Set-Cookie') // '' ),
            'CSRF foreign Origin login through _run_backend: refused, no cookie minted' )
          or diag "code=$fcode";
        my ( $lcode, $lbody, $lheaders ) = $ask->( 'POST', '/login', base => $helper_base,
            body => 'username=csrf-helper&password=csrf-password-546&redirect_to=/app/welcome' );
        my ($csrf_cookie) = ( $lheaders->header('Set-Cookie') // '' ) =~ /\A([^;]+)/;
        my ( $ocode, $obody ) = $ask->( 'GET', '/logout', base => $helper_base,
            headers => { Cookie => $csrf_cookie // '', 'Sec-Fetch-Site' => 'cross-site' } );
        my $csrf_user = $auth->verify_user(
            username => 'csrf-helper', password => 'csrf-password-546' ) ? 1 : 0;
        my ( $acode, $abody ) = $ask->( 'GET', '/app/welcome', base => $helper_base,
            headers => { Cookie => $csrf_cookie // '' } );
        ok( $lcode == 302 && $csrf_cookie && $ocode == 403 && $csrf_user
              && $acode == 200 && $abody =~ /welcome body/,
            'CSRF cross-site GET logout through _run_backend: refused, the one-shot account and session both stand' )
          or diag "login=$lcode logout=$ocode user=$csrf_user after=$acode";

        $config->save_global_web_settings( no_editor => 1 );
        # Host/CSRF beside read-only. Precedence between
        # auth, CSRF and the mode gate is not in the ACs
        # and is unruled (Ruth), so either refusal passes;
        # the hard fact is refused, nothing runs, no page
        # or editor served. Login/logout below stay hard:
        # no cookie minted, account and session standing.
        for my $path ( '/ajax/probe.txt?type=text', '/app/welcome', '/' ) {
            my $before = _count('ajax.runs');
            my ( $code, $body ) = _attempt( sub {
                $ask->( 'GET', $path, headers => { Host => 'evil.example' } ) } );
            ok( ( $code == 401 || ( $code == 403 && $body =~ /read-only no-editor/i ) )
                  && _count('ajax.runs') == $before
                  && $body !~ /AJAX_RAN|welcome body|instruction-form/,
                "read-only Host rebinding $path: refused either way, nothing runs or is served" )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        {
            my $before = _count('ajax.runs');
            my ( $code, $body ) = _attempt( sub {
                $ask->( 'GET', '/ajax/probe.txt?type=text',
                    headers => { 'Sec-Fetch-Site' => 'cross-site' } ) } );
            ok( $code == 403 && $body !~ /AJAX_RAN/
                  && _count('ajax.runs') == $before,
                'read-only cross-site ajax: refused either way, nothing runs' )
              or diag "code=$code body=" . substr( $body, 0, 160 );
            my ( $fc, $fb, $fh ) = $ask->( 'POST', '/login', base => $helper_base,
                headers => { Origin => 'https://evil.example' },
                body => 'username=csrf-helper&password=csrf-password-546&redirect_to=/app/welcome' );
            ok( $fc == 403 && !( $fh->header('Set-Cookie') // '' ),
                'read-only foreign Origin login: CSRF refused, no cookie' )
              or diag "code=$fc";
            my ( $oc, $ob ) = $ask->( 'GET', '/logout', base => $helper_base,
                headers => { Cookie => $csrf_cookie // '', 'Sec-Fetch-Site' => 'cross-site' } );
            my $stands = $auth->verify_user(
                username => 'csrf-helper', password => 'csrf-password-546' ) ? 1 : 0;
            my ( $ac, $ab ) = $ask->( 'GET', '/app/welcome', base => $helper_base,
                headers => { Cookie => $csrf_cookie // '' } );
            ok( $oc == 403 && $stands && $ac == 200 && $ab =~ /welcome body/,
                'read-only cross-site logout: self-guarded, account and session stand' )
              or diag "logout=$oc user=$stands after=$ac";
        }
        for my $cell (@encoded) {
            my ( $name, $path, $counter ) = @{$cell};
            my $before = _count($counter);
            my ( $code, $body ) = _attempt( sub { $ask->( 'GET', $path ) } );
            ok( ( ( $code == 403 && $body =~ /read-only no-editor/i )
                    || ( $name =~ /double-encoded/ && $code == 404 ) )
                  && _count($counter) == $before,
                "encoded path, $name: read-only named 403 or double-decode 404, nothing runs" )
              or diag "code=$code count=" . _count($counter) . "/$before"
              . ' body=' . substr( $body, 0, 160 );
        }
        {
            my $before = _count('coded.runs');
            my ( $code, $body ) = _attempt( sub { $ask->( 'GET', '/app/coded%252fedit' ) } );
            ok( ( $code == 403 || $code == 404 ) && $body !~ /instruction-form/
                  && _count('coded.runs') == $before,
                'encoded path, double-encoded slash editor: read-only serves no form and runs nothing' )
              or diag "code=$code body=" . substr( $body, 0, 160 );
        }
        $judge_methods->('read-only');
        # The singleton stop at this entry, judged at the kill
        # seam: the gated table's 204 is unconditional and the
        # POST body name is ignored by the product (the browser
        # sends the name in the query), so status alone proves
        # no wiring. Normal query stop fires the kill once;
        # read-only refuses and never fires it.
        {
            my $psgi_kills = 0;
            no warnings 'redefine';
            local *Developer::Dashboard::PageRuntime::_kill_saved_ajax_singleton =
              sub { $psgi_kills++; return 1 };
            my ( $code, $body ) = $ask->( 'GET', '/ajax/singleton/stop?singleton=PROBE546' );
            ok( $code == 403 && $body =~ /read-only no-editor/i && $psgi_kills == 0,
                'Dancer singleton stop: read-only refuses by name and the kill never fires' )
              or diag "code=$code kills=$psgi_kills";
            $config->save_global_web_settings( no_editor => 0 );
            ( $code, $body ) = $ask->( 'GET', '/ajax/singleton/stop?singleton=PROBE546' );
            ok( $code == 204 && $psgi_kills == 1,
                'Dancer singleton stop, control: normal mode reaches the kill seam exactly once' )
              or diag "code=$code kills=$psgi_kills";
        }
        $config->save_global_web_settings( no_editor => 0 );
    }

    # Shadowing by a runtime alias: POST /logout and POST
    # /favicon.ico fall back past the GET built-ins, so an
    # alias can claim them - and the gate must claim them
    # back in read-only. Written and unlinked inside this
    # one passage, so no other cell ever sees the file.
    # POST /logout with no alias is the 404 divergence
    # from the App seam, judged in the reads by its GET.
    my $shadow_file = File::Spec->catfile( $paths->config_root, 'routes.json' );
    _wfile( $shadow_file,
        qq|{"ajax":{"probe.txt":{"path":"/logout","aliases":["/favicon.ico"],"type":"text"}}}\n|,
        0644 );
    for my $path (qw(/logout /favicon.ico)) {
        my $before = _count('ajax.runs');
        my ( $code, $body ) = _attempt( sub { $ask->( 'POST', $path, body => '' ) } );
        ok( $code == 200 && $body =~ /AJAX_RAN/ && _count('ajax.runs') == $before + 1,
            "Dancer shadowed POST $path, control: the runtime alias claims the fallback" )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }

    $config->save_global_web_settings( no_editor => 1 );
    for my $path (qw(/logout /favicon.ico)) {
        my $before = _count('ajax.runs');
        my ( $code, $body ) = _attempt( sub { $ask->( 'POST', $path, body => '' ) } );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && _count('ajax.runs') == $before,
            "Dancer shadowed POST $path: read-only refuses the alias by name" )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }
    unlink $shadow_file or die "unlink $shadow_file: $!";
    for my $cell (@gated) {
        my ( $name, $method, $path, $body, $counter ) = @{$cell};
        my $before = defined $counter ? _count($counter) : 0;
        my ( $code, $answer ) = _attempt( sub {
            $ask->( $method, $path, defined $body ? ( body => $body ) : () ) } );
        # HEAD carries no body to name the refusal in: the
        # status and the empty answer are the whole pin.
        ok( $code == 403
              && ( $method eq 'HEAD' ? $answer eq '' : $answer =~ /read-only no-editor/i )
              && $answer !~ /instruction-form/
              && ( !defined $counter || _count($counter) == $before ),
            "Dancer entry $name: read-only refuses by name and nothing acts" )
          or diag "code=$code body=" . substr( $answer, 0, 160 );
    }
    {
        my ( $code, $body ) = $ask->( 'GET', '/app/no-such-546' );
        ok( ( $code == 404 || ( $code == 403 && $body =~ /read-only no-editor/i ) )
              && $body !~ /instruction-form/,
            'Dancer entry missing page: read-only 404 or named gate, no blank template' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        my $standing = _bytes( $store->page_file('editable') );
        ( $code, $body ) = $ask->( 'POST', '/app/editable/edit',
            body => 'mode=render&instruction=' . uri_escape(
                "TITLE: Editable\n${sep}BOOKMARK: editable\n${sep}HTML: hostile-546\n" ) );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && ( _bytes( $store->page_file('editable') ) // '' ) eq ( $standing // '' ),
            'Dancer entry editor POST: read-only refuses by name, the bytes stand' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }
    $judge_reads->('read-only');
    $judge_tokens->( 'read-only',
        sub { $_[0] == 403 && $_[1] =~ /read-only no-editor/i } );
    {
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        my ( $code, $body ) = $ask->( 'GET', "/?mode=render&token=$H" );
        ok( $code == 403 && $body =~ /read-only no-editor/i,
            'Dancer entry HTML-only token: read-only stays 403 by name' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }
    {
        my %session = ( base => $helper_base, headers => { Cookie => $cookie // '' } );
        my ( $code, $body ) = $ask->( 'GET', '/app/welcome', %session );
        ok( $code == 200 && $body =~ /welcome body/,
            'Dancer session welcome: read-only keeps the read' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        my $before = _count('ajax.runs');
        ( $code, $body ) = $ask->( 'GET', '/ajax/probe.txt?type=text', %session );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && _count('ajax.runs') == $before,
            'Dancer session ajax: read-only refuses by name, the counter still' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        ( $code, $body ) = $ask->( 'POST', '/login', base => $helper_base,
            body => 'username=psgi-helper&password=psgi-password-546&redirect_to=/app/welcome' );
        ok( $code == 302,
            'Dancer login again: the auth exception answers in read-only too' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        # HEAD /logout on its own minted user and session,
        # so the defect today cannot cascade into the cells
        # after it. The state is the pin, never the status
        # alone: the one-shot account and its session both
        # stand, whatever honest answer the fix chooses.
        $auth->add_user( username => 'head-helper', password => 'head-password-546' );
        my ( $hcode, $hbody, $hheaders ) = $ask->( 'POST', '/login', base => $helper_base,
            body => 'username=head-helper&password=head-password-546&redirect_to=/app/welcome' );
        my ($head_cookie) = ( $hheaders->header('Set-Cookie') // '' ) =~ /\A([^;]+)/;
        my %head = ( base => $helper_base, headers => { Cookie => $head_cookie // '' } );
        my ($head_status) = $ask->( 'HEAD', '/logout', %head );
        my $user_stands = $auth->verify_user(
            username => 'head-helper', password => 'head-password-546' ) ? 1 : 0;
        my ( $after_code, $after_body ) = $ask->( 'GET', '/app/welcome', %head );
        { local $TODO = 'adjacent follow-up: HEAD logout deletion, reads-stay AC is login/logout';
        ok( $hcode == 302 && $head_cookie
              && $head_status
              && $user_stands && $after_code == 200 && $after_body =~ /welcome body/,
            'Dancer HEAD logout: the user and the session both stand, a safe method deletes nothing' )
          or diag "login=$hcode head=$head_status user=$user_stands after=$after_code"; }
        # The documented one-shot logout itself: the
        # session dies and the cookie stands expired. That
        # the account goes with it is the standing design,
        # not pinned here as wanted.
        my $headers;
        ( $code, $body, $headers ) = $ask->( 'GET', '/logout', %session );
        ok( $code == 302 && ( $headers->header('Location') // '' ) eq '/login'
              && ( $headers->header('Set-Cookie') // '' ) =~ /dashboard_session=;.*Max-Age=0/,
            'Dancer logout: read-only still signs out, 302 to the login, cookie expired' )
          or diag "code=$code location=" . ( $headers->header('Location') // 'none' );
        ( $code, $body ) = $ask->( 'GET', '/app/welcome', %session );
        ok( $code == 401, 'Dancer session after logout: dead, the challenge again' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }

    # Phase two: the skill Dashboard.pm written, a fresh
    # app over it. The baseline the core answered 404 is
    # the path the catch-all now claims, the same variable
    # both sides, so the masking is proven, not assumed.
    my $lib = File::Spec->catdir( $paths->skills_root, 'issue546-route-skill', 'lib' );
    _wfile( File::Spec->catfile( $lib, 'Dashboard.pm' ), <<'SKILL', 0644 );
package Local::Issue546RouteSkill;
use strict;
use warnings;
use Dancer2 appname => 'DeveloperDashboard';
my $run = sub {
    open my $fh, '>>', $ENV{HOME} . '/skill-route.runs' or die $!;
    print {$fh} "run\n";
    close $fh;
    return 'SKILL_ROUTE_RAN';
};
get '/issue546-skill-route' => $run;
post '/issue546-skill-route' => $run;
put '/issue546-skill-route' => $run;
del '/issue546-skill-route' => $run;
patch '/issue546-skill-route' => $run;
get '/issue546-skill-get-only' => $run;
get qr{.*} => $run;
1;
SKILL
    $config->save_global_web_settings( no_editor => 0 );
    $build->();
    for my $method (qw(GET POST PUT DELETE PATCH)) {
        my $before = _count('skill-route.runs');
        my ( $code, $body ) = $ask->($method);
        ok( $code == 200 && $body =~ /SKILL_ROUTE_RAN/
              && _count('skill-route.runs') == $before + 1,
            "skill Dashboard.pm $method, control: normal mode executes the route" )
          or diag "code=$code body=$body count=" . _count('skill-route.runs');
    }
    {
        my $before = _count('skill-route.runs');
        my ($code) = $ask->( 'HEAD', '/issue546-skill-get-only' );
        ok( $code == 200 && _count('skill-route.runs') == $before + 1,
            'skill Dashboard.pm HEAD on a GET-only route, control: the handler runs' )
          or diag "code=$code count=" . _count('skill-route.runs') . " before=$before";
    }
    {
        my $before = _count('skill-route.runs');
        my ( $code, $body ) = $ask->( 'GET', $baseline );
        ok( $code == 200 && $body =~ /SKILL_ROUTE_RAN/
              && _count('skill-route.runs') == $before + 1,
            'skill catch-all, control: the baseline the core answered 404 is claimed by the skill' )
          or diag "code=$code body=$body count=" . _count('skill-route.runs');
        $before = _count('skill-route.runs');
        ( $code, $body ) = $ask->( 'POST', $baseline, body => 'x=1' );
        ok( $code == 404 && _count('skill-route.runs') == $before,
            'skill catch-all POST baseline, control: a GET catch-all mints no POST' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }
    # The core under the catch-all, normal mode, before any
    # read-only cell leans on it: a read-only ajax refusal
    # here proves nothing alone, because the skill catch-all
    # returns the identical named 403 if the core vanished.
    # Every core-registered gated GET re-runs and must act
    # as the core, its counter exactly once and the skill
    # counter unmoved. The fallback-only GETs are the other
    # half of the design, stated plainly: skill routes stand
    # before the final catch-all, so a skill qr{.*} claims
    # the custom and /skill spellings in normal mode, the
    # target counter unmoved. That masking is pinned as the
    # standing design, not blessed as core precedence; if
    # Ryan rules core fallback routes must outrank a skill
    # catch-all, those two cells are the ones to flip.
    {
        my %core_get = map { $_ => 1 } (
            'blank editor', 'saved ajax GET', 'skill ajax',
            'skill page by the app spelling', 'editor GET',
            'source GET', 'singleton stop GET',
        );
        my %fallback_get = map { $_ => 1 } (
            'custom skill ajax, the fallback', 'skill coded page GET',
        );
        for my $cell (@gated) {
            my ( $name, $method, $path, $body, $counter, $want, $marker ) = @{$cell};
            next if $method ne 'GET';
            my $skill_before = _count('skill-route.runs');
            my $before = defined $counter ? _count($counter) : 0;
            my ( $code, $answer ) = _attempt( sub { $ask->( 'GET', $path ) } );
            if ( $core_get{$name} ) {
                ok( $code == $want && $answer =~ $marker
                      && $answer !~ /SKILL_ROUTE_RAN/
                      && _count('skill-route.runs') == $skill_before
                      && ( !defined $counter || _count($counter) == $before + 1 ),
                    "skill catch-all, core $name, control: normal mode is the core itself, acting once, the skill never runs" )
                  or diag "code=$code skill=" . _count('skill-route.runs') . "/$skill_before"
                  . ' body=' . substr( $answer, 0, 160 );
            }
            elsif ( $fallback_get{$name} ) {
                ok( $code == 200 && $answer =~ /SKILL_ROUTE_RAN/
                      && _count('skill-route.runs') == $skill_before + 1
                      && ( !defined $counter || _count($counter) == $before ),
                    "skill catch-all, fallback $name: the skill claims it in normal mode, the target never acts" )
                  or diag "code=$code skill=" . _count('skill-route.runs') . "/$skill_before"
                  . ' body=' . substr( $answer, 0, 160 );
            }
        }
    }
    $config->save_global_web_settings( no_editor => 1 );
    for my $method (qw(GET POST PUT DELETE PATCH)) {
        my $before = _count('skill-route.runs');
        my ( $code, $body ) = $ask->($method);
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && _count('skill-route.runs') == $before,
            "skill Dashboard.pm $method: read-only refuses by name and nothing executes" )
          or diag "code=$code body=$body count=" . _count('skill-route.runs')
          . " before=$before";
    }
    {
        my $before = _count('skill-route.runs');
        my ($code) = $ask->( 'HEAD', '/issue546-skill-get-only' );
        ok( $code == 403 && _count('skill-route.runs') == $before,
            'skill Dashboard.pm HEAD on a GET-only route: read-only refuses, nothing executes' )
          or diag "code=$code count=" . _count('skill-route.runs') . " before=$before";
    }
    {
        my $before = _count('skill-route.runs');
        my $status = Local::PSGITest::request( $psgi,
            HTTP::Request::Common::GET('http://127.0.0.1/system/status') );
        my $body = $status->content // '';
        ok( $status->code == 200 && $body =~ /"status"\s*:/
              && $body !~ /SKILL_ROUTE_RAN/
              && _count('skill-route.runs') == $before,
            'skill catch-all: a built-in route answers itself, the skill never runs' )
          or diag "code=" . $status->code . " count=" . _count('skill-route.runs')
          . " before=$before body=" . substr( $body, 0, 200 );
        my ( $code, $answer ) = $ask->( 'GET', '/app/welcome' );
        ok( $code == 200 && $answer =~ /welcome body/
              && _count('skill-route.runs') == $before,
            'skill catch-all: read-only keeps the saved page, the skill counter unmoved' )
          or diag "code=$code count=" . _count('skill-route.runs') . "/$before";
        my $ajax = _count('ajax.runs');
        ( $code, $answer ) = $ask->( 'GET', '/ajax/probe.txt?type=text' );
        ok( $code == 403 && $answer =~ /read-only no-editor/i
              && _count('ajax.runs') == $ajax
              && _count('skill-route.runs') == $before,
            'skill catch-all: read-only ajax is the named refusal, never the skill' )
          or diag "code=$code body=" . substr( $answer, 0, 160 );
        ( $code, $answer ) = $ask->( 'POST', $baseline, body => 'x=1' );
        ok( $code == 404 && _count('skill-route.runs') == $before,
            'skill catch-all POST baseline: read-only 404 too, nothing executes' )
          or diag "code=$code body=" . substr( $answer, 0, 160 );
    }
    {
        my $before = _count('skill-route.runs');
        my ( $code, $body ) = $ask->( 'GET', $baseline );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && _count('skill-route.runs') == $before,
            'skill catch-all: a path only the skill claims is still refused, nothing executes' )
          or diag "code=$code body=$body";
    }
}


# Confinement, the spellings and scopes the keyed marker
# still leaks through. The marker is keyed by root, but a
# choice saved outside any project stands under the empty
# key and the read falls back to it for every project with
# no choice of its own, so an outside --editor cancels a
# repo true it was never aimed at. The save also writes
# the plain web.no_editor beside the marker, so a second
# project whose repo says nothing about the editor reads
# the first project's choice out of the plain merge. The
# key is a canonicalised string, never a resolved one, so
# the same project reached through a symlinked working
# directory misses its own choice. And the operator files
# are read primary first, so an empty-key choice in the
# canonical home answers before the project-specific
# choice standing under .d2 is ever looked at. Behaviour
# only, no schema keys: fresh objects in every phase, so
# no memoised root or layer selection can carry one phase
# into the next, and each cell stands under its own HOME.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
    delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
    local $ENV{PWD} = $home;
    my $phase = sub {
        my ( $fresh, $dir, $code, %args ) = @_;
        chdir $dir or die "chdir $dir: $!";
        $ENV{PWD} = $dir;
        my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
        my $fcfg   = Developer::Dashboard::Config->new(
            files => Developer::Dashboard::FileRegistry->new( paths => $fpaths ),
            paths => $fpaths, %args );
        my $value = $code->( $fcfg, $fpaths );
        chdir $home or die "chdir $home: $!";
        $ENV{PWD} = $home;
        return $value;
    };
    my $project = sub {
        my ( $fresh, $name, $repo_json, %opt ) = @_;
        my $proj = File::Spec->catdir( $fresh, $name );
        make_path( File::Spec->catdir( $proj, '.git' ) );
        make_path( File::Spec->catdir( $proj, '.developer-dashboard' ) )
          if !$opt{no_layer};
        _wfile( File::Spec->catfile( $proj, '.developer-dashboard.json' ),
            $repo_json, 0644 );
        return $proj;
    };
    my $choice = sub {
        my ( $fresh, $dir, %args ) = @_;
        return $phase->( $fresh, $dir,
            sub { $_[0]->web_settings->{no_editor} }, %args );
    };
    my $save = sub {
        my ( $fresh, $dir, $no_editor, %args ) = @_;
        $phase->( $fresh, $dir,
            sub { $_[0]->save_global_web_settings( no_editor => $no_editor ) },
            %args );
        return;
    };
    # The skip is the test's own ancestor walk, never the
    # product's current_project_root: a product that
    # invents a root over a bare temporary directory must
    # fail the premise below, not skip itself green.
    my $git_above = sub {
        my ($dir) = @_;
        for ( 1 .. 64 ) {
            return 1 if -e File::Spec->catfile( $dir, '.git' );
            my @parts = File::Spec->splitdir($dir);
            pop @parts;
            my $up = File::Spec->catdir(@parts);
            $up = File::Spec->rootdir if $up eq '';
            return 0 if $up eq $dir;
            $dir = $up;
        }
        return 0;
    };

    # Outside any project: the choice belongs to that scope
    # alone, never to a project that never chose.
    {
        my $fresh = tempdir( CLEANUP => 1 );
        local $ENV{HOME} = $fresh;
        my $proj = $project->( $fresh, 'proj', qq|{"web":{"no_editor":true}}\n| );
        my $outside = File::Spec->catdir( $fresh, 'outside' );
        make_path($outside);
        my $root = $phase->( $fresh, $outside,
            sub { $_[1]->current_project_root } );
      SKIP: {
            skip 'the temporary directory stands inside a git project here', 5
              if $git_above->($outside);
            ok( !defined $root,
                'outside premise: no project root stands over the outside directory' );
            is( $choice->( $fresh, $proj, repo_root => $proj ), 1,
                'outside premise: the repo true stands, no operator choice yet' );
            $save->( $fresh, $outside, 1 );
            is( $choice->( $fresh, $outside ), 1,
                'outside control: --no-editor outside takes effect there' );
            $save->( $fresh, $outside, 0 );
            is( $choice->( $fresh, $outside ), 0,
                'guard: the outside --editor flips it back, never the plain default' );
            is( $choice->( $fresh, $proj, repo_root => $proj ), 1,
                'an --editor saved outside any project never overrides a project repo true' );
        }
    }

    # The plain value beside the marker: a project whose
    # repo says nothing must not inherit another project's
    # explicit choice through the merged home config.
    {
        my $fresh = tempdir( CLEANUP => 1 );
        local $ENV{HOME} = $fresh;
        my $one = $project->( $fresh, 'proj-one', qq|{"web":{"no_editor":false}}\n| );
        my $two = $project->( $fresh, 'proj-two', qq|{"other":1}\n| );
        is( $choice->( $fresh, $two, repo_root => $two ), 0,
            'plain-leak premise: a repo silent on the editor reads read-only off' );
        $save->( $fresh, $one, 1, repo_root => $one );
        is( $choice->( $fresh, $one, repo_root => $one ), 1,
            'plain-leak control: the explicit --no-editor beats its own repo false' );
        is( $choice->( $fresh, $two, repo_root => $two ), 0,
            'one project --no-editor never leaks into a silent project as a plain value' );
    }

    # One project, two spellings: no repo_root is handed in,
    # so the root is the working directory's own, logical
    # symlink spelling and all.
    {
        my $fresh = tempdir( CLEANUP => 1 );
        local $ENV{HOME} = $fresh;
        my $real = $project->( $fresh, 'proj-real', qq|{"web":{"no_editor":false}}\n| );
        _wfile( File::Spec->catfile( $real, '546-same-project' ), "same\n", 0644 );
        my $link = File::Spec->catdir( $fresh, 'proj-link' );
        my $linked = eval { symlink( $real, $link ) or die $!; 1 };
      SKIP: {
            skip 'this platform gives the test no directory symlink', 4
              if !$linked;
            ok( -e File::Spec->catfile( $link, '546-same-project' ),
                'symlink premise: the link names the project itself' );
            $save->( $fresh, $real, 1 );
            is( $choice->( $fresh, $real ), 1,
                'symlink control: the explicit --no-editor stands in the real directory' );
            is( $choice->( $fresh, $link ), 1,
                'the same project through a symlinked working directory keeps its choice' );

            # The root handed in by its linked spelling, no
            # working directory to resolve it first: bare
            # abs_path resolves no link on Windows
            # (PathIdentity says so itself), so a key built
            # from it alone names one project twice.
            is( $choice->( $fresh, $fresh, repo_root => $link ), 1,
                'the same project handed in by its symlinked spelling keeps its choice' );
        }
    }

    # The combination: a project-specific choice under .d2,
    # the canonical home appearing, then an outside choice
    # landing in that canonical file. The specific choice
    # must still answer for its project.
    {
        my $fresh = tempdir( CLEANUP => 1 );
        local $ENV{HOME} = $fresh;
        make_path( File::Spec->catdir( $fresh, '.d2' ) );
        my $proj = $project->( $fresh, 'proj', qq|{"web":{"no_editor":false}}\n|,
            no_layer => 1 );
        my $outside = File::Spec->catdir( $fresh, 'outside' );
        make_path($outside);
        my $root = $phase->( $fresh, $outside,
            sub { $_[1]->current_project_root } );
      SKIP: {
            skip 'the temporary directory stands inside a git project here', 5
              if $git_above->($outside);
            ok( !defined $root,
                'canonical-outside premise: no project root over the outside directory' );
            $save->( $fresh, $proj, 1, repo_root => $proj );
            my $canonical = File::Spec->catdir( $fresh, '.developer-dashboard' );
            ok( !-d $canonical
                  && $choice->( $fresh, $proj, repo_root => $proj ) == 1,
                'canonical-outside premise: only .d2 stands, the project choice in force' );
            make_path($canonical);
            $save->( $fresh, $outside, 1 );
            is( $choice->( $fresh, $outside ), 1,
                'canonical-outside control: --no-editor outside takes effect there' );
            $save->( $fresh, $outside, 0 );
            is( $choice->( $fresh, $outside ), 0,
                'guard: the outside --editor flips it back after the canonical appears' );
            is( $choice->( $fresh, $proj, repo_root => $proj ), 1,
                'a .d2 project choice survives the canonical appearing and an outside --editor' );
        }
    }

    # Home itself is one scope, not every scope (Ryan's
    # confinement ruling): the outside cells above stand in
    # a directory under HOME, never in HOME itself. A choice
    # saved with the working directory exactly HOME and no
    # project over it belongs to that root alone, so it must
    # not answer for a project that never chose. The home
    # read is made load-bearing both ways - read-only on
    # first, then off - so the --editor guard cannot pass on
    # the plain default. The project carries its own .git,
    # layer and repo value, as the cells above.
    {
        my $fresh = tempdir( CLEANUP => 1 );
        local $ENV{HOME} = $fresh;
        my $proj = $project->( $fresh, 'proj', qq|{"web":{"no_editor":true}}\n| );
        my $root = $phase->( $fresh, $fresh,
            sub { $_[1]->current_project_root } );
      SKIP: {
            skip 'the temporary directory stands inside a git project here', 6
              if $git_above->($fresh);
            ok( !defined $root,
                'home-cwd premise: no project root stands over HOME itself' );
            is( $choice->( $fresh, $proj, repo_root => $proj ), 1,
                'home-cwd premise: the repo true stands, no operator choice yet' );
            $save->( $fresh, $fresh, 1 );
            is( $choice->( $fresh, $fresh ), 1,
                'home-cwd control: --no-editor saved at HOME takes effect at HOME' );
            $save->( $fresh, $fresh, 0 );
            is( $choice->( $fresh, $fresh ), 0,
                'guard: --editor saved at HOME flips HOME itself back off' );
            is( $choice->( $fresh, $proj, repo_root => $proj ), 1,
                'an --editor saved at HOME never overrides a project repo true' );
            $save->( $fresh, $proj, 0, repo_root => $proj );
            is( $choice->( $fresh, $proj, repo_root => $proj ), 0,
                'guard: the project own explicit --editor still beats its repo true' );
        }
    }

    # The reverse, which confinement demands in the same
    # words: a scope's choice belongs to that scope alone,
    # and a silent project inherits no other scope's choice
    # (the plain-leak cell above), so --no-editor saved at
    # HOME itself must not make a project whose repo says
    # nothing about the editor read-only. Its own choice
    # still does.
    {
        my $fresh = tempdir( CLEANUP => 1 );
        local $ENV{HOME} = $fresh;
        my $proj = $project->( $fresh, 'proj', qq|{"other":1}\n| );
        my $root = $phase->( $fresh, $fresh,
            sub { $_[1]->current_project_root } );
      SKIP: {
            skip 'the temporary directory stands inside a git project here', 5
              if $git_above->($fresh);
            ok( !defined $root,
                'home-cwd reverse premise: no project root stands over HOME itself' );
            is( $choice->( $fresh, $proj, repo_root => $proj ), 0,
                'home-cwd reverse premise: a repo silent on the editor reads read-only off' );
            $save->( $fresh, $fresh, 1 );
            is( $choice->( $fresh, $fresh ), 1,
                'guard: --no-editor saved at HOME still answers at HOME' );
            is( $choice->( $fresh, $proj, repo_root => $proj ), 0,
                'a --no-editor saved at HOME never makes a silent project read-only' );
            $save->( $fresh, $proj, 1, repo_root => $proj );
            is( $choice->( $fresh, $proj, repo_root => $proj ), 1,
                'guard: the silent project own explicit --no-editor still takes effect' );
        }
    }
}

# One directory, a symlinked spelling, no deadlock: the
# relative-layer cell above, with the second spelling an
# absolute symlink to the home runtime instead. Absolutising
# cannot save this one - both spellings already stand
# absolute - so the save lock must know one file by more
# than its string, or the operator hold waits on the layered
# hold for ever in one process. Today the save never reaches
# the lock: layer discovery matches the home runtime to the
# symlinked layer by identity and then dies because it is
# no lexical descendant of that spelling - one defect
# standing in front of the other, and the cell asks only
# that the explicit save completes and stands, whichever
# order they fall in. The premise therefore names the one
# directory through the filesystem, never through the layer
# discovery under test. The save runs in a child the parent
# bounds and kills, so the red is a failure, never a hung
# suite.
{
    my $fresh = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $fresh;
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
    my $runtime = File::Spec->catdir( $fresh, '.developer-dashboard' );
    make_path($runtime);
    my $link = File::Spec->catdir( $fresh, 'runtime-link' );
    my $linked = eval { symlink( $runtime, $link ) or die $!; 1 };
  SKIP: {
        skip 'this platform gives the test no directory symlink', 3
          if !$linked;
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = $link;
        _wfile( File::Spec->catfile( $fresh, '.developer-dashboard.json' ),
            qq|{"web":{"no_editor":false}}\n|, 0644 );
        chdir $fresh or die "chdir $fresh: $!";
        my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
        my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
        my $fcfg   = Developer::Dashboard::Config->new(
            files => $ffiles, paths => $fpaths, repo_root => $fresh );
        _wfile( File::Spec->catfile( $link, '546-same-dir' ), "same\n", 0644 );
        ok( -e File::Spec->catfile( $runtime, '546-same-dir' ),
            'lock-symlink premise: the symlinked runtime layer is the home runtime' );
        my $done = File::Spec->catfile( $fresh, 'save-done' );
        my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
        my $script = File::Spec->catfile( $fresh, 'symlink-save.pl' );
        _wfile( $script, <<'CHILD', 0644 );
use strict; use warnings;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
my ( $fresh, $done, $link ) = @ARGV;
$ENV{HOME} = $fresh;
$ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = $link;
delete $ENV{DEVELOPER_DASHBOARD_CONFIGS};
delete $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
delete $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
chdir $fresh or die "chdir $fresh: $!";
my $paths = Developer::Dashboard::PathRegistry->new( home => $fresh );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new(
    files => $files, paths => $paths, repo_root => $fresh );
my $saved = eval { $config->save_global_web_settings( no_editor => 1 ); 1 };
my $error = $@ // '';
open my $fh, '>:raw', $done or die "write $done: $!";
print {$fh} $saved ? "ok\n" : "error: $error";
close $fh;
CHILD
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X,
            '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
            '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
            '-I' . File::Spec->catdir( $repo, 'lib' ),
            $script, $fresh, $done, $link ], {} );
        my $deadline = time() + 15;
        select( undef, undef, undef, 0.05 ) while !-e $done && time() < $deadline;
        Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' )
          if !-e $done;
        _bounded_wait($pid);
        my $outcome = '';
        if ( open my $fh, '<:raw', $done ) { local $/; $outcome = <$fh> // ''; close $fh }
        ok( $outcome eq "ok\n",
            'an explicit save over a symlinked runtime layer completes, never deadlocks' )
          or diag $outcome eq '' ? 'no outcome inside 15 seconds: the save hung'
            : "outcome=$outcome";
        my $after = eval { $fcfg->web_settings->{no_editor} };
        my $read_error = $@ // '';
        chdir $home or die "chdir $home: $!";
        is( $after, 1,
            'the symlinked-layer explicit --no-editor stands against the repo false' )
          or diag "read error: $read_error";
    }
    chdir $home or die "chdir $home: $!";
}

# The readiness probe must knock on the requested family
# too: _port_accepting_connections maps every host carrying
# a colon to 127.0.0.1, so a dead ::1 child beside a real
# 127.0.0.1 bystander reads ready in both branches, and a
# real ::1 listener nobody enumerated never reads ready at
# all. Enumeration stands empty at the established seam, so
# what is judged is the probe alone. Named, not pinned here:
# an enumerated bystander is a different question, because
# contention for a colon host stands port-only today and
# every listed pid contends, whatever family it bound.
{
    chdir $home or die "chdir $home: $!";
    my $have_ip = eval { require IO::Socket::IP; 1 };
    my $accepts = sub {
        my ( $host, $port ) = @_;
        my $sock = $host =~ /:/
          ? ( $have_ip && IO::Socket::IP->new(
                PeerHost => $host, PeerPort => $port, Proto => 'tcp', Timeout => 1 ) )
          : IO::Socket::INET->new(
                PeerAddr => $host, PeerPort => $port, Proto => 'tcp', Timeout => 1 );
        return 0 if !$sock;
        close $sock;
        return 1;
    };
    my $v6 = $have_ip && IO::Socket::IP->new(
        LocalHost => '::1', LocalPort => 0, Listen => 128, ReuseAddr => 1 );
    $v6 = undef if $v6 && $accepts->( '127.0.0.1', $v6->sockport );
    my $listener;
    for ( 1 .. 5 ) {
        $listener = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 128, ReuseAddr => 1,
        ) or die "listen: $!";
        last if !$v6 || $listener->sockport != $v6->sockport;
        close $listener;
        $listener = undef;
    }
    my $port = $listener->sockport;
    my $usable = $accepts->( '127.0.0.1', $port ) && !$accepts->( '::1', $port );
  SKIP: {
        skip 'this loopback does not separate 127.0.0.1 from ::1', 5
          if !$usable;
        ok( $usable,
            'ipv6 premise: a real listener accepts on 127.0.0.1, nothing on ::1' );
        my $manager = Developer::Dashboard::RuntimeManager->new(
            app_builder => sub { die "app_builder must not be reached\n" },
            config => $config, files => $files, paths => $paths,
            runner => Developer::Dashboard::CollectorRunner->new(
                collectors => Developer::Dashboard::Collector->new( paths => $paths ),
                config => $config, files => $files, paths => $paths ),
        );
        my $dead = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'exit 0' ], {} );
        _bounded_wait($dead);
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS} = 3;
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS} = 2;
        my %state = ( host => '::1', port => $port, workers => 1,
            ssl => 0, status => 'running', pid => $dead );
        my $windows;
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::is_windows =
          sub { return $windows };
        local *Developer::Dashboard::RuntimeManager::running_web =
          sub { return { %state } };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
          sub { return () };
        local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
          sub { return {} };
        local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval =
          sub { return 0.01 };
        for my $branch ( [ 'posix', 0 ], [ 'windows', 1 ] ) {
            my ($name) = @{$branch};
            $windows = $branch->[1];
            $state{port} = $port;
            is( $manager->_web_runtime_ready( $dead, $port, '::1' ) ? 1 : 0, 0,
                "readiness $name: the probe never re-admits a 127.0.0.1 bystander to a ::1 serve" );
        }
      SKIP: {
            skip 'no ::1 listener stands on this platform', 2 if !$v6;
            for my $branch ( [ 'posix', 0 ], [ 'windows', 1 ] ) {
                my ($name) = @{$branch};
                $windows = $branch->[1];
                $state{port} = $v6->sockport;
                is( $manager->_web_runtime_ready( $dead, $v6->sockport, '::1' ) ? 1 : 0, 1,
                    "readiness $name guard: a real ::1 listener accepting still reads ready" );
            }
        }
    }
    close $listener if $listener;
    close $v6 if $v6;
}

# The singleton stop, with a worker to lose: the cells at
# the top refuse a stop nobody stands behind, so a gate
# that answered 403 after killing would pass them. A titled
# worker ticks a counter; a twin first proves the platform
# kill reaches such a worker in normal mode, and where it
# does not - a $0 title no process table shows - only the
# kill-dependent cells skip; the refusal by name is
# judged everywhere. Where it does, the stop is refused by
# name and the worker goes on ticking. Every wait bounded,
# every worker reaped whatever happens.
{
    chdir $home or die "chdir $home: $!";
    $config->save_global_web_settings( no_editor => 0 );
    my $stamp = 'ISSUE546-' . $$ . '-' . int( rand(1_000_000) );
    my $worker = sub {
        my ( $name, $counter ) = @_;
        return Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e',
              '$0 = "d2 ajax: ' . $name . '"; my $f = shift @ARGV;'
              . ' while (1) { open my $fh, ">>", $f or die $!;'
              . ' print {$fh} "run\n"; close $fh;'
              . ' select undef, undef, undef, 0.05 }',
              File::Spec->catfile( $home, $counter ) ], {} );
    };
    my $reap = sub {
        my ($pid) = @_;
        eval { Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' ) };
        eval { _bounded_wait($pid) };
        return;
    };
    my $grows_past = sub {
        my ( $counter, $mark ) = @_;
        my $deadline = Time::HiRes::time() + 10;
        select( undef, undef, undef, 0.05 )
          while _count($counter) <= $mark && Time::HiRes::time() < $deadline;
        return _count($counter) > $mark ? 1 : 0;
    };
    # The kill itself, counted at its own seam and judged
    # on every host: a title no process table shows can
    # skip the ticks below, but it cannot skip whether the
    # refused stop called the kill at all. The wrapper
    # counts and calls through, so the platform kill
    # still lands wherever it can.
    my $kills = 0;
    my $real_kill = \&Developer::Dashboard::PageRuntime::_kill_saved_ajax_singleton;
    no warnings 'redefine';
    local *Developer::Dashboard::PageRuntime::_kill_saved_ajax_singleton =
      sub { $kills++; return $real_kill->(@_) };
    my $twin = $worker->( "$stamp-twin", 'singleton-twin.runs' );
    my $ticking = $grows_past->( 'singleton-twin.runs', 0 );
    my ($twin_code) = _req( _app($config), path => '/ajax/singleton/stop',
        query => "singleton=$stamp-twin" );
    my $killed = 0;
    if ($ticking) {
        my $deadline = Time::HiRes::time() + 6;
        my $last     = _count('singleton-twin.runs');
        my $stable   = Time::HiRes::time();
        while ( Time::HiRes::time() < $deadline ) {
            select( undef, undef, undef, 0.05 );
            my $now = _count('singleton-twin.runs');
            if ( $now != $last ) { $last = $now; $stable = Time::HiRes::time(); next }
            if ( Time::HiRes::time() - $stable >= 0.8 ) { $killed = 1; last }
        }
    }
    $reap->($twin);
    # The refusal by name is judged on every host: only
    # the kill control and the still-ticking proof need a
    # kill that lands, and skipping the refusal with them
    # would leave the gate itself unjudged wherever a
    # title is invisible.
    my $guard = $worker->( "$stamp-guard", 'singleton-guard.runs' );
    $grows_past->( 'singleton-guard.runs', 0 );
    $config->save_global_web_settings( no_editor => 1 );
    my ( $code, $body ) = _req( _app($config), path => '/ajax/singleton/stop',
        query => "singleton=$stamp-guard" );
    my $alive = $grows_past->( 'singleton-guard.runs',
        _count('singleton-guard.runs') );
    $reap->($guard);
    ok( $code == 403 && $body =~ /read-only no-editor/i,
        'singleton stop: read-only refuses by name with a worker standing' )
      or diag "code=$code body=$body";
    ok( $twin_code == 204 && $kills == 1,
        'singleton kill seam: the normal stop called the kill once and the refused stop never called it' )
      or diag "twin=$twin_code kills=$kills";
    ok( $alive,
        'singleton stop: the refused stop leaves the worker alive and ticking' );
  SKIP: {
        skip 'the platform singleton kill reaches no titled worker here', 1
          if !$killed;
        ok( $killed,
            'singleton control: a normal stop kills the titled twin, its ticks cease' );
    }
}


# CodeRabbit 08:24. A plain home web.no_editor the
# operator configured independently is a default for
# projects with no choice of their own, not part of any
# scoped choice: saving --editor for A must not delete
# it and silently make silent B editable. And an overlay
# named 0 is a real directory to PathRegistry (nonempty,
# not truthy), so provenance must stand in that overlay,
# never leak into home where an unset overlay reads it.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fresh = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $fresh;
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my ( $a, $b ) = map { File::Spec->catdir( $fresh, $_ ) } qw(proj-a proj-b);
    make_path( File::Spec->catdir( $a, '.git' ), File::Spec->catdir( $b, '.git' ) );
    my $cfg = sub { Developer::Dashboard::Config->new(
        files => $ffiles, paths => $fpaths, repo_root => $_[0] ) };
    chdir $fresh or die "chdir $fresh: $!";
    _wfile( File::Spec->catfile( $fpaths->home_runtime_path, 'config', 'config.json' ),
        qq|{"web":{"no_editor":true}}\n|, 0644 );
    ok( $cfg->($a)->web_settings->{no_editor} == 1
          && $cfg->($b)->web_settings->{no_editor} == 1,
        'plain default premise: both silent projects read the home read-only default' );
    $cfg->($a)->save_global_web_settings( no_editor => 0 );
    is( $cfg->($a)->web_settings->{no_editor}, 0,
        'guard: the scoped --editor still wins in its own project' );
    is( $cfg->($b)->web_settings->{no_editor}, 1,
        'a scoped choice never deletes the independent plain home default' );

    my $fresh2 = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $fresh2;
    my $paths2 = Developer::Dashboard::PathRegistry->new( home => $fresh2 );
    my $files2 = Developer::Dashboard::FileRegistry->new( paths => $paths2 );
    my $proj = File::Spec->catdir( $fresh2, 'proj' );
    make_path( File::Spec->catdir( $proj, '.git' ) );
    chdir $proj or die "chdir $proj: $!";
    my $cfg2 = sub { Developer::Dashboard::Config->new(
        files => $files2, paths => $paths2, repo_root => $proj ) };
    my ( $root, $with );
    {
        local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY} = '0';
        $root = $paths2->config_root;
        $cfg2->()->save_global_web_settings( no_editor => 1 );
        $with = $cfg2->()->web_settings->{no_editor};
    }
    # Not a string comparison of $root: rel2abs resolves
    # the working directory physically, so on macOS the
    # /var (or /tmp) tempdir spelling comes back under
    # /private and the same directory fails eq. The
    # marker standing in the expected directory is the
    # selection, whatever the spelling.
    my $overlay_bytes = '';
    if ( open my $ofh, '<:raw',
        File::Spec->catfile( $proj, '0', 'config.json' ) ) {
        local $/; $overlay_bytes = <$ofh> // ''; close $ofh;
    }
    ok( $overlay_bytes =~ /no_editor_explicit/ && $with == 1,
        'overlay 0 premise: the registry selects it and the choice reads back under it' )
      or diag "root=$root with=$with overlay=$overlay_bytes";
    is( $cfg2->()->web_settings->{no_editor}, 0,
        'overlay 0: the choice stands in the overlay, never leaked into home' );
    chdir $home or die "chdir $home: $!";
}

# CONFIGS=0 is NOT overlay 0: PathRegistry tests
# truthiness for CONFIGS, so 0 selects no replacement
# root and config_root is the project layer. Treating
# it as set in Config alone puts provenance in a layer
# a cloned repo ships.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fresh = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $fresh;
    my $paths3 = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $files3 = Developer::Dashboard::FileRegistry->new( paths => $paths3 );
    my $proj = File::Spec->catdir( $fresh, 'proj' );
    make_path( File::Spec->catdir( $proj, '.git' ),
        File::Spec->catdir( $proj, '.developer-dashboard' ) );
    _wfile( File::Spec->catfile( $proj, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":false}}\n|, 0644 );
    chdir $proj or die "chdir $proj: $!";
    my $cfg3 = sub { Developer::Dashboard::Config->new(
        files => $files3, paths => $paths3, repo_root => $proj ) };
    my $with;
    {
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = '0';
        $cfg3->()->save_global_web_settings( no_editor => 1 );
        $with = $cfg3->()->web_settings->{no_editor};
    }
    is( $with, 1, 'CONFIGS 0 premise: the explicit choice reads back' );
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    is( $cfg3->()->web_settings->{no_editor}, 1,
        'CONFIGS 0 selects no root, so provenance stands at home, never the project layer' );
    my $layer_file = File::Spec->catfile( $proj,
        '.developer-dashboard', 'config', 'config.json' );
    my $layer_bytes = '';
    if ( open my $lfh, '<:raw', $layer_file ) {
        local $/; $layer_bytes = <$lfh> // ''; close $lfh;
    }
    ok( -d File::Spec->catdir( $proj, '.developer-dashboard' )
          && $layer_bytes !~ /no_editor_explicit/,
        'CONFIGS 0: the standing project layer carries no provenance marker' )
      or diag "layer=$layer_bytes";
    chdir $home or die "chdir $home: $!";
}

# The /skill page routes (Ryan's ruling: gated, blanket,
# inside skill_route_response). A skill page is not a
# configured saved page the operator placed: its CODE
# blocks, its nav fragment and its template PERL all
# execute for whoever asks, a plain page included through
# the nav alone, and the custom routes.json alias lands
# in the same response. So read-only refuses the whole
# route by name - executing shapes, the bookmarks JSON
# and the raw-url redirect alike, and unknown skill or
# bookmark with the identical refusal, never an oracle
# for what is installed. Reads that execute nothing stay:
# status, the skill's static js, jquery. Self-contained
# and late, its own skill and counters, because its nav
# fragment joins every page render from here on.
# The /app spelling and nav inclusion in saved rendering
# are pinned in the everywhere block below.
{
    chdir $home or die "chdir $home: $!";
    my $skill = File::Spec->catdir( $paths->skills_root, 'issue546-skill-page' );
    my $sep = ':' . ( '-' x 80 ) . ":\n";
    my $page = sub {
        my ( $id, $body, $code ) = @_;
        return "TITLE: $id\n${sep}BOOKMARK: $id\n${sep}HTML: $body\n"
          . ( defined $code ? "${sep}CODE1: $code" : '' );
    };
    my $dash = sub { File::Spec->catfile( $skill, 'dashboards', @_ ) };
    _wfile( File::Spec->catfile( $skill, 'config', 'config.json' ),
        qq|{"skill_name":"issue546-skill-page"}\n|, 0644 );
    _wfile( $dash->('index'),
        $page->( 'index', 'SKIDX', _counter_code( 'sk-index.runs', 'SK_INDEX_RAN' ) ), 0644 );
    _wfile( $dash->('coded'),
        $page->( 'coded', 'SKCODED', _counter_code( 'sk-coded.runs', 'SK_CODED_RAN' ) ), 0644 );
    _wfile( $dash->('plain'), $page->( 'plain', 'SKPLAIN' ), 0644 );
    _wfile( $dash->( 'deep', 'nested' ),
        $page->( 'nested', 'SKNESTED', _counter_code( 'sk-nested.runs', 'SK_NESTED_RAN' ) ), 0644 );
    _wfile( $dash->( 'nav', 'probe.tt' ),
        $page->( 'nav', 'SKNAV', _counter_code( 'sk-nav.runs', 'SK_NAV_RAN' ) ), 0644 );
    _wfile( $dash->('templ'),
        $page->( 'templ',
            '[% PERL %] open my $fh, ">>", $ENV{HOME} . "/sk-tt.runs";'
              . ' print {$fh} "run\n"; close $fh; print "SK_TT_RAN"; [% END %]' ),
        0644 );
    _wfile( $dash->('away'), "https://example.invalid/x?a=1\n", 0644 );
    # The local raw-url spelling: the caller parameters
    # merge into the redirect target, so a caller CODE
    # token rides the Location back to this dashboard's
    # own root. Judged followed, below.
    _wfile( $dash->('homeward'), "http://127.0.0.1/?mode=render\n", 0644 );
    _wfile( $dash->( 'public', 'js', 'probe.js' ), "var issue546probe=1;\n", 0644 );
    _wfile( File::Spec->catfile( $skill, 'config', 'routes.json' ),
        qq|{ "/alias-coded" : "/app/coded" }\n|, 0644 );
    ok( -e $dash->('coded') && -e $dash->( 'nav', 'probe.tt' )
          && _count('sk-coded.runs') == 0 && _count('sk-nav.runs') == 0,
        'skill page premise: fixtures stand, no counter has moved' );

    my $base = '/skill/issue546-skill-page';
    # Name, request, the page counter (undef where the nav
    # is the whole execution). The nav counter is judged
    # in every cell beside it.
    my @cells = (
        [ 'coded page',        [ path => "$base/coded" ],            'sk-coded.runs' ],
        [ 'double-slash index', [ path => "$base//" ],               'sk-index.runs' ],
        [ 'bookmarks coded',   [ path => "$base/bookmarks/coded" ],  'sk-coded.runs' ],
        [ 'deep nested',       [ path => "$base/deep/nested" ],      'sk-nested.runs' ],
        [ 'nav fragment itself', [ path => "$base/nav/probe.tt" ],   undef ],
        [ 'plain page through its nav', [ path => "$base/plain" ],   undef ],
        [ 'template PERL',     [ path => "$base/templ" ],            'sk-tt.runs' ],
        [ 'slashed coded',     [ path => "$base//coded//" ],         'sk-coded.runs' ],
        [ 'POST coded', [ path => "$base/coded", method => 'POST', body => 'x=2' ],
            'sk-coded.runs' ],
        [ 'custom alias',      [ path => '/alias-coded' ],           'sk-coded.runs' ],
        [ 'custom alias POST', [ path => '/alias-coded', method => 'POST', body => 'x=1' ],
            'sk-coded.runs' ],
    );
    $config->save_global_web_settings( no_editor => 0 );
    my $normal = _app($config);
    for my $cell (@cells) {
        my ( $name, $args, $counter ) = @{$cell};
        my $nav_before  = _count('sk-nav.runs');
        my $page_before = defined $counter ? _count($counter) : 0;
        my ( $code, $body ) = _req( $normal, @{$args} );
        ok( $code == 200 && _count('sk-nav.runs') > $nav_before
              && ( !defined $counter || _count($counter) > $page_before ),
            "skill $name, control: normal mode executes, nav and page counters move" )
          or diag "code=$code nav=" . _count('sk-nav.runs') . "/$nav_before"
          . ( defined $counter ? " $counter=" . _count($counter) . "/$page_before" : '' )
          . ' body=' . substr( $body, 0, 160 );
    }
    my @nonexec = (
        [ 'bookmarks JSON', [ path => "$base/bookmarks" ], 200, qr/"coded"/ ],
        [ 'raw-url redirect', [ path => "$base/away" ],    302, qr/Redirecting/ ],
        [ 'unknown skill', [ path => '/skill/issue546-no-such/coded' ], 404, qr/not found/i ],
        [ 'missing bookmark', [ path => "$base/missing" ],  404, qr/not found/i ],
    );
    for my $cell (@nonexec) {
        my ( $name, $args, $want, $marker ) = @{$cell};
        my ( $code, $body ) = _req( $normal, @{$args} );
        ok( $code == $want && $body =~ $marker,
            "skill $name, control: normal mode answers $want" )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }

    {
        # Followed as a browser follows it, probed live
        # first: normal mode with the opt-in set answers
        # 302 with the caller token merged into the
        # Location, and the root it points at executes
        # the CODE. Either honest fix passes - the named
        # refusal at the skill route itself, or a redirect
        # whose followed Location draws it - but a 200 at
        # the end of the chain, token stripped or token
        # run, is not the AC's refusal. Read-only needs no
        # twin: the blanket /skill refusal below judges the
        # same response, raw-url redirect included, before
        # any Location is built.
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        my $before = _count('page-token.runs');
        my $r = eval {
            $normal->handle( path => "$base/homeward",
                query => 'token=' . uri_escape($page_token),
                remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
        };
        my ( $code, $body ) = $@ ? ( 0, "died: $@" )
          : ( $r->[0], ref $r->[2] ? '' : ( $r->[2] // '' ) );
        my $location = ( $r && $r->[3] ) ? ( $r->[3]{Location} // '' ) : '';
        if ( $code == 302
            && $location =~ m{\Ahttps?://[^/]+(/[^?]*)(?:\?(.*))?\z}s )
        {
            my ( $path, $query ) = ( $1, $2 // '' );
            ( $code, $body ) =
              _attempt( sub { _req( $normal, path => $path, query => $query ) } );
        }
        ok( _transient_refusal( $code, $body ) && $body !~ /PAGE_TOKEN_RAN/
              && _count('page-token.runs') == $before,
            'skill local raw-url carrying a caller CODE token: the redirect followed draws the named 403, nothing executes' )
          or diag "code=$code count=" . _count('page-token.runs') . "/$before"
          . ' location=' . substr( $location, 0, 120 )
          . ' body=' . substr( $body, 0, 160 );
    }

    $config->save_global_web_settings( no_editor => 1 );
    my $gated = _app($config);
    for my $cell ( @cells, map { [ $_->[0], $_->[1], 'sk-coded.runs' ] } @nonexec ) {
        my ( $name, $args, $counter ) = @{$cell};
        my $nav_before  = _count('sk-nav.runs');
        my $page_before = defined $counter ? _count($counter) : 0;
        my ( $code, $body ) = _req( $gated, @{$args} );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && _count('sk-nav.runs') == $nav_before
              && ( !defined $counter || _count($counter) == $page_before ),
            "skill $name: read-only refuses by name, both counters unmoved" )
          or diag "code=$code nav=" . _count('sk-nav.runs') . "/$nav_before"
          . ( defined $counter ? " $counter=" . _count($counter) . "/$page_before" : '' )
          . ' body=' . substr( $body, 0, 160 );
    }
    for my $read (
        [ '/system/status', qr/"status"\s*:/, 'status' ],
        [ '/js/issue546-skill-page/probe.js', qr/issue546probe/, 'skill static js' ],
        [ '/js/jquery.js', qr/jQuery/, 'jquery' ],
      )
    {
        my ( $path, $marker, $name ) = @{$read};
        my $nav_before = _count('sk-nav.runs');
        my ( $code, $body ) = _req( $gated, path => $path );
        ok( $code == 200 && $body =~ $marker
              && _count('sk-nav.runs') == $nav_before,
            "skill gate guard: read-only keeps $name, nothing executes" )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }
}

# Skill code everywhere (Ryan's ruling, widening the
# /skill gate above): the /app spelling of a skill page
# and the skill nav fragments that join saved page
# rendering must not execute in read-only either, or
# the /skill refusal is a spelling test. The boundary
# is provenance, not rendering: the operator's own
# saved CODE and saved nav CODE still execute in
# read-only (scope A, unchanged), in the same response
# whose skill nav counters must not move. One app
# object flipped live, so a nav cache built in normal
# mode cannot carry execution, or its absence, across
# the flip unjudged.
{
    chdir $home or die "chdir $home: $!";
    my $sep = ':' . ( '-' x 80 ) . ":\n";
    my $page = sub {
        my ( $id, $body, $code ) = @_;
        return "TITLE: $id\n${sep}BOOKMARK: $id\n${sep}HTML: $body\n"
          . ( defined $code ? "${sep}CODE1: $code" : '' );
    };
    _wfile( File::Spec->catfile( $paths->skills_root,
            'issue546-skill-page', 'dashboards', 'nav', 'templ.tt' ),
        $page->( 'navtempl',
            '[% PERL %] open my $fh, ">>", $ENV{HOME} . "/sk-nav-tt.runs";'
              . ' print {$fh} "run\n"; close $fh; print "SK_NAV_TT_RAN"; [% END %]' ),
        0644 );
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'nav', 'own.tt' ),
        $page->( 'ownnav', 'OWNNAV', _counter_code( 'own-nav.runs', 'OWN_NAV_RAN' ) ),
        0644 );
    ok( _count('sk-nav-tt.runs') == 0 && _count('own-nav.runs') == 0,
        'skill everywhere premise: new nav counters stand at zero' );

    my $app_base = '/app/issue546-skill-page';
    my @app_cells = (
        [ 'coded page', [ path => "$app_base/coded" ],       'sk-coded.runs' ],
        [ 'index',      [ path => $app_base ],               'sk-index.runs' ],
        [ 'deep nested', [ path => "$app_base/deep/nested" ], 'sk-nested.runs' ],
        [ 'plain through its nav', [ path => "$app_base/plain" ], undef ],
        [ 'template PERL', [ path => "$app_base/templ" ],    'sk-tt.runs' ],
        [ 'POST coded',
            [ path => "$app_base/coded", method => 'POST', body => 'x=2' ],
            'sk-coded.runs' ],
    );
    # Saved renders: name, path, body marker, the saved
    # page counter where the page itself is coded.
    my @saved = (
        [ 'plain saved', '/app/welcome', qr/welcome body/, undef ],
        [ 'coded saved', '/app/coded',   qr/CODED_RAN/,    'coded.runs' ],
        [ 'provider',    '/app/acted',   qr/acted body/,   undef ],
    );
    my $skill_counters = sub {
        return join '/', map { _count($_) }
          qw(sk-nav.runs sk-nav-tt.runs);
    };

    $config->save_global_web_settings( no_editor => 0 );
    my $live = _app($config);
    for my $cell (@app_cells) {
        my ( $name, $args, $counter ) = @{$cell};
        my $nav_before  = _count('sk-nav.runs');
        my $tt_before   = _count('sk-nav-tt.runs');
        my $page_before = defined $counter ? _count($counter) : 0;
        my ( $code, $body ) = _req( $live, @{$args} );
        ok( $code == 200 && _count('sk-nav.runs') > $nav_before
              && _count('sk-nav-tt.runs') > $tt_before
              && ( !defined $counter || _count($counter) > $page_before ),
            "skill /app $name, control: normal mode executes page and both nav shapes" )
          or diag "code=$code nav=" . $skill_counters->() . "/$nav_before/$tt_before"
          . ( defined $counter ? " $counter=" . _count($counter) . "/$page_before" : '' )
          . ' body=' . substr( $body, 0, 160 );
    }
    {
        my ( $code, $body ) = _req( $live, path => "$app_base/away" );
        ok( $code == 302 && $body =~ /Redirecting/,
            'skill /app raw-url, control: normal mode redirects' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
    }
    for my $cell (@saved) {
        my ( $name, $path, $marker, $counter ) = @{$cell};
        my $nav_before = _count('sk-nav.runs');
        my $tt_before  = _count('sk-nav-tt.runs');
        my $own_before = _count('own-nav.runs');
        my ( $code, $body ) = _req( $live, path => $path );
        ok( $code == 200 && $body =~ $marker
              && _count('sk-nav.runs') > $nav_before
              && _count('sk-nav-tt.runs') > $tt_before
              && _count('own-nav.runs') > $own_before,
            "$name render, control: skill nav CODE, skill nav PERL and saved nav all execute" )
          or diag "code=$code nav=" . $skill_counters->() . "/$nav_before/$tt_before"
          . ' own=' . _count('own-nav.runs') . "/$own_before"
          . ' body=' . substr( $body, 0, 160 );
    }

    $config->save_global_web_settings( no_editor => 1 );
    for my $cell ( @app_cells,
        [ 'raw-url redirect', [ path => "$app_base/away" ], 'sk-coded.runs' ] )
    {
        my ( $name, $args, $counter ) = @{$cell};
        my $nav_before  = $skill_counters->();
        my $page_before = defined $counter ? _count($counter) : 0;
        my ( $code, $body ) = _req( $live, @{$args} );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && $skill_counters->() eq $nav_before
              && ( !defined $counter || _count($counter) == $page_before ),
            "skill /app $name: read-only refuses by name, no skill counter moves" )
          or diag "code=$code nav=" . $skill_counters->() . "/$nav_before"
          . ( defined $counter ? " $counter=" . _count($counter) . "/$page_before" : '' )
          . ' body=' . substr( $body, 0, 160 );
    }
    for my $cell (@saved) {
        my ( $name, $path, $marker, $counter ) = @{$cell};
        my $nav_before  = $skill_counters->();
        my $own_before  = _count('own-nav.runs');
        my $page_before = defined $counter ? _count($counter) : 0;
        my ( $code, $body ) = _req( $live, path => $path );
        ok( $code == 200 && $body =~ $marker
              && $skill_counters->() eq $nav_before
              && _count('own-nav.runs') > $own_before
              && ( !defined $counter || _count($counter) > $page_before ),
            "$name render: read-only keeps the page and saved CODE, skill nav never executes" )
          or diag "code=$code nav=" . $skill_counters->() . "/$nav_before"
          . ' own=' . _count('own-nav.runs') . "/$own_before"
          . ( defined $counter ? " $counter=" . _count($counter) . "/$page_before" : '' )
          . ' body=' . substr( $body, 0, 160 );
    }
}

# The ajax gate is judged when the code runs, not only
# when the response is built: _legacy_ajax_response checks
# no_editor at build and hands back a stream closure the
# server invokes later, so a response built while editable
# and streamed after read-only comes into force must
# refuse inside the closure. The status is already built
# by then, so the refusal is the standing read-only
# sentence in the streamed body, with no execution.
# The saved file is the one arm that may still reach
# the closure: caller token code is refused before
# load in every mode, so a token ajax response must
# never be a stream at all, which the last cell pins
# instead of draining one.
{
    chdir $home or die "chdir $home: $!";
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'ajax', 'streamprobe.txt' ),
        _counter_code( 'ajax-stream.runs', 'STREAM_AJAX_RAN' ), 0700 );
    my $stream_token =
      encode_payload( _counter_code( 'token-stream.runs', 'STREAM_TOKEN_RAN' ) );
    my $is_stream = sub {
        my ($r) = @_;
        return ref $r->[2] eq 'HASH' && ref $r->[2]{stream} eq 'CODE';
    };
    my $drain = sub {
        my ($r) = @_;
        return '' if !$is_stream->($r);
        my $out = '';
        $r->[2]{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        return $out;
    };

    $config->save_global_web_settings( no_editor => 0 );
    my $live = _app($config);
    my $build = sub {
        my (%args) = @_;
        return $live->handle( %args, remote_addr => '127.0.0.1',
            headers => { host => '127.0.0.1' } );
    };
    my @cells = (
        [ 'saved ajax stream', 'ajax-stream.runs', 'STREAM_AJAX_RAN', sub {
            $build->( path => '/ajax/streamprobe.txt', query => 'type=text' ) } ],
    );
    for my $cell (@cells) {
        my ( $name, $counter, $marker, $call ) = @{$cell};
        my $before = _count($counter);
        my $control = $call->();
        ok( $control->[0] == 200 && $is_stream->($control)
              && _count($counter) == $before,
            "$name, control premise: built while editable, execution deferred to the stream" )
          or diag "code=$control->[0] count=" . _count($counter) . "/$before";
        my $cbody = $drain->($control);
        ok( _count($counter) == $before + 1 && index( $cbody, $marker ) >= 0,
            "$name, control: invoking the stream while editable executes" )
          or diag "count=" . _count($counter) . "/$before body=$cbody";

        my $held = $call->();
        ok( $held->[0] == 200 && $is_stream->($held)
              && _count($counter) == $before + 1,
            "$name premise: built again while editable, execution still deferred" )
          or diag "code=$held->[0] count=" . _count($counter) . "/$before";
        $config->save_global_web_settings( no_editor => 1 );
        is( $config->web_settings->{no_editor}, 1,
            "$name premise: read-only in force before the held stream runs" );
        my $body = $drain->($held);
        ok( _count($counter) == $before + 1
              && $body =~ /read-only no-editor/i
              && index( $body, $marker ) < 0,
            "$name: a stream invoked under read-only refuses by name, nothing executes" )
          or diag "count=" . _count($counter) . "/$before body=$body";
        $config->save_global_web_settings( no_editor => 0 );
    }
    {
        # Built, never drained: today this is a 200 stream
        # closure holding the decoded caller code, and
        # draining it would be the execution itself. The
        # AC answer is the named 403 at build, in normal
        # mode with the opt-in set, no stream handed back.
        my $before = _count('token-stream.runs');
        my $r = eval {
            $build->( path => '/ajax',
                query => 'type=text&token=' . uri_escape($stream_token) );
        };
        my ( $code, $body ) = $@ ? ( 0, "died: $@" )
          : ( $r->[0], ref $r->[2] ? '' : ( $r->[2] // '' ) );
        ok( $r && !$is_stream->($r) && _transient_refusal( $code, $body )
              && $body !~ /STREAM_TOKEN_RAN/
              && _count('token-stream.runs') == $before,
            'token ajax: normal mode with the opt-in set refuses by name at build, never a stream, nothing executes' )
          or diag "code=$code stream=" . ( $r && $is_stream->($r) ? 1 : 0 )
          . ' count=' . _count('token-stream.runs') . "/$before"
          . ' body=' . substr( $body, 0, 200 );
    }
}

# An explicit save commits whole or not at all: the layered
# host and port are written before the operator choice is
# attempted, so a --no-editor that dies on a garbled home
# config must not leave the new bind behind for the next
# serve to inherit once the operator repairs the file -
# read-only off, on 0.0.0.0, from a save that was refused.
# The same save over a valid home config persists the
# settings and the policy together.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fresh = tempdir( CLEANUP => 1 );
    my $repo  = File::Spec->catdir( $fresh, 'repo' );
    my $layer = File::Spec->catdir( $repo, '.developer-dashboard' );
    _wfile( File::Spec->catfile( $layer, 'config', 'config.json' ),
        qq|{"web":{"host":"127.0.0.1","port":17890}}\n|, 0644 );
    my $gpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $gfiles = Developer::Dashboard::FileRegistry->new( paths => $gpaths );
    my $gcfg   = Developer::Dashboard::Config->new(
        files => $gfiles, paths => $gpaths, repo_root => $repo );
    my $file = File::Spec->catfile(
        $gpaths->home_runtime_path, 'config', 'config.json' );
    _wfile( $file, "{}\n", 0644 );
    chdir $repo or die "chdir $repo: $!";
    my $standing = $gcfg->web_settings;
    ok( $gpaths->runtime_root eq $layer
          && $standing->{host} eq '127.0.0.1' && $standing->{port} == 17890
          && $standing->{no_editor} == 0,
        'partial-commit premise: layer active, 127.0.0.1:17890 standing, read-only off' )
      or diag 'runtime_root=' . $gpaths->runtime_root
      . " host=$standing->{host} port=$standing->{port}";

    _wfile( $file, "{\"collectors\":[{\"name\":\"keep-me\"}],\"web\":{\n", 0644 );
    my $saved = eval {
        $gcfg->save_global_web_settings(
            no_editor => 1, host => '0.0.0.0', port => 17891 );
        1;
    };
    my $error = $@ // '';
    ok( !$saved && index( $error, $file ) >= 0,
        'explicit --no-editor with a new bind over a garbled home config dies naming the file' )
      or diag "saved=" . ( $saved // 'undef' ) . " error=$error file=$file";
    # The operator repairs the garbled file; only then can
    # the standing settings be read back at all, and they
    # must be the ones from before the refused save.
    _wfile( $file, "{}\n", 0644 );
    my $after = $gcfg->web_settings;
    ok( $after->{host} eq '127.0.0.1' && $after->{port} == 17890
          && $after->{no_editor} == 0,
        'a refused explicit save leaves the standing host, port and policy unchanged' )
      or diag "host=$after->{host} port=$after->{port} no_editor=$after->{no_editor}";

    $gcfg->save_global_web_settings(
        no_editor => 1, host => '0.0.0.0', port => 17891 );
    my $kept = $gcfg->web_settings;
    chdir $home or die "chdir $home: $!";
    ok( $kept->{host} eq '0.0.0.0' && $kept->{port} == 17891
          && $kept->{no_editor} == 1,
        'partial-commit guard: the valid save persists bind and policy together' )
      or diag "host=$kept->{host} port=$kept->{port} no_editor=$kept->{no_editor}";
}

# The same whole-or-not-at-all contract where the garbled
# check cannot help (CodeRabbit 6410219926): the operator
# config is valid, so it passes the pre-save validation,
# the layered bind is written, and only then does the
# operator save fail - its lock path stands as a directory,
# a different lock from the project layer's, so nothing
# earlier can trip on it. The refused --no-editor must not
# leave the wide host and new port standing with read-only
# off. Removing the lock directory and repeating the
# identical save is the guard: the lock was the sole
# blocker, and bind and policy then persist together.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fresh = tempdir( CLEANUP => 1 );
    my $repo  = File::Spec->catdir( $fresh, 'repo' );
    my $layer = File::Spec->catdir( $repo, '.developer-dashboard' );
    _wfile( File::Spec->catfile( $layer, 'config', 'config.json' ),
        qq|{"web":{"host":"127.0.0.1","port":17890}}\n|, 0644 );
    my $lpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $lfiles = Developer::Dashboard::FileRegistry->new( paths => $lpaths );
    my $lcfg   = Developer::Dashboard::Config->new(
        files => $lfiles, paths => $lpaths, repo_root => $repo );
    my $file = File::Spec->catfile(
        $lpaths->home_runtime_path, 'config', 'config.json' );
    _wfile( $file, "{}\n", 0644 );
    # A directory can never be opened as the lock file, on
    # any platform or as root.
    make_path( $file . '.lock' );
    local $ENV{HOME} = $fresh;
    chdir $repo or die "chdir $repo: $!";
    my $standing = $lcfg->web_settings;
    ok( $lpaths->runtime_root eq $layer && -d $file . '.lock'
          && $standing->{host} eq '127.0.0.1' && $standing->{port} == 17890
          && $standing->{no_editor} == 0,
        'lock-failure premise: layer active, valid home config, operator lock blocked' )
      or diag 'runtime_root=' . $lpaths->runtime_root
      . " host=$standing->{host} port=$standing->{port}";
    my $saved = eval {
        $lcfg->save_global_web_settings(
            no_editor => 1, host => '0.0.0.0', port => 17891 );
        1;
    };
    my $error = $@ // '';
    ok( !$saved && $error =~ /Unable to persist the explicit --no-editor/,
        'explicit --no-editor with a new bind over a blocked operator lock dies by name' )
      or diag "saved=" . ( $saved // 'undef' ) . " error=$error";
    my $after = $lcfg->web_settings;
    ok( $after->{host} eq '127.0.0.1' && $after->{port} == 17890
          && $after->{no_editor} == 0,
        'a lock-failed explicit save leaves the standing host, port and policy unchanged' )
      or diag "host=$after->{host} port=$after->{port} no_editor=$after->{no_editor}";
    File::Path::remove_tree( $file . '.lock' );
    $lcfg->save_global_web_settings(
        no_editor => 1, host => '0.0.0.0', port => 17891 );
    my $kept = $lcfg->web_settings;
    chdir $home or die "chdir $home: $!";
    ok( $kept->{host} eq '0.0.0.0' && $kept->{port} == 17891
          && $kept->{no_editor} == 1,
        'lock-failure guard: lock cleared, the identical save persists bind and policy' )
      or diag "host=$kept->{host} port=$kept->{port} no_editor=$kept->{no_editor}";
}

# An operator choice that cannot be read fails closed,
# never silently editable (CodeRabbit 6410219926). Only
# the genuinely reachable shapes are pinned, each proven
# by probe at this head: garbled JSON already dies in
# load_global, in the canonical home and in the .d2 alias
# alike (runtime_layers carries both home names, so both
# are global files), a top-level non-object dies there
# too, and a non-object web with no repo layer dies in
# web_settings. What slips through is valid JSON whose
# choice is unreadable: _operator_editor_choice treats a
# non-object web, a non-object marker, a non-object root
# entry or an entry without its value as no choice at
# all, and a null value as an explicit --editor - so a
# repo saying false wins over a --no-editor the operator
# really saved. Each cell saves that choice through the
# product first, proves it in force, and corrupts only
# the named shape; the non-object web needs the repo
# layer joined in, because the repo web object is what
# replaces it in the merge and stops the upstream die.
# The contract is never editable silently, not one
# mechanism: a loud die and no_editor=1 are both safe,
# exactly as the socket gate already judges it
# (WebSocket _no_editor_now evals web_settings and an
# unreadable policy answers 1), so either passes.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    require JSON::PP;
    my $json = JSON::PP->new->canonical;
    my $stage = sub {
        my (%opts) = @_;
        my $fresh = tempdir( CLEANUP => 1 );
        my $repo  = File::Spec->catdir( $fresh, 'repo' );
        _wfile( File::Spec->catfile( $repo, '.developer-dashboard.json' ),
            qq|{"web":{"no_editor":$opts{repo_value}}}\n|, 0644 );
        make_path( File::Spec->catdir( $fresh, '.d2' ) ) if $opts{alias_only};
        my $cpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
        my $cfiles = Developer::Dashboard::FileRegistry->new( paths => $cpaths );
        my $ccfg   = Developer::Dashboard::Config->new(
            files => $cfiles, paths => $cpaths, repo_root => $repo );
        return ( $fresh, $repo, $cpaths, $ccfg );
    };
    my $corrupt = sub {
        my ( $file, $mangle ) = @_;
        open my $fh, '<:raw', $file or die "read $file: $!";
        local $/;
        my $cfg = $json->decode( <$fh> );
        close $fh;
        my $marker = $cfg->{web}{no_editor_explicit};
        die "premise lost: no marker object in $file"
          if ref($marker) ne 'HASH' || !keys %{$marker};
        $mangle->( $cfg, $marker );
        _wfile( $file, $json->encode($cfg) . "\n", 0644 );
    };
    my $never_editable = sub {
        my ( $ccfg, $name ) = @_;
        my $settings = eval { $ccfg->web_settings };
        my $error    = $@ // '';
        ok( ( !$settings && $error ne '' )
              || ( $settings && $settings->{no_editor} == 1 ),
            "$name: never silently editable - a loud die or read-only" )
          or diag 'settings='
          . ( $settings ? "no_editor=$settings->{no_editor}" : 'none' )
          . " error=$error";
    };

    for my $case (
        [ 'web is not an object', sub { $_[0]->{web} = [] } ],
        [ 'marker is not an object',
            sub { $_[0]->{web}{no_editor_explicit} = 1 } ],
        [ 'root entry is not an object',
            sub { $_[1]->{$_} = 1 for keys %{ $_[1] } } ],
        [ 'root entry carries no value',
            sub { $_[1]->{$_} = {} for keys %{ $_[1] } } ],
        [ 'root entry value is null',
            sub { $_[1]->{$_} = { no_editor => undef } for keys %{ $_[1] } } ],
      )
    {
        my ( $name, $mangle ) = @{$case};
        my ( $fresh, $repo, $cpaths, $ccfg ) = $stage->( repo_value => 'false' );
        local $ENV{HOME} = $fresh;
        chdir $repo or die "chdir $repo: $!";
        $ccfg->save_global_web_settings( no_editor => 1 );
        is( $ccfg->web_settings->{no_editor}, 1,
            "unreadable choice premise ($name): saved --no-editor in force over repo false" );
        $corrupt->(
            File::Spec->catfile(
                $cpaths->home_runtime_path, 'config', 'config.json' ),
            $mangle );
        $never_editable->( $ccfg, "unreadable operator choice, $name" );
        chdir $home or die "chdir $home: $!";
    }

    # The alias is the same operator: a choice saved under
    # .d2, the canonical home standing valid and empty
    # beside it, must not be skipped on the way to editable
    # when its root entry is the unreadable part.
    {
        my ( $fresh, $repo, $cpaths, $ccfg ) =
          $stage->( repo_value => 'false', alias_only => 1 );
        local $ENV{HOME} = $fresh;
        chdir $repo or die "chdir $repo: $!";
        $ccfg->save_global_web_settings( no_editor => 1 );
        _wfile( File::Spec->catfile(
                $fresh, '.developer-dashboard', 'config', 'config.json' ),
            "{}\n", 0644 );
        is( $ccfg->web_settings->{no_editor}, 1,
            'unreadable alias premise: .d2 --no-editor in force, canonical valid and empty' );
        $corrupt->(
            File::Spec->catfile( $fresh, '.d2', 'config', 'config.json' ),
            sub { $_[1]->{$_} = 1 for keys %{ $_[1] } } );
        $never_editable->( $ccfg, 'unreadable .d2 root entry beside a valid canonical' );
        chdir $home or die "chdir $home: $!";
    }

    # Guards: no operator file at all is not an unreadable
    # choice - the repo value stands in both directions -
    # and a valid explicit --editor stays editable, so a
    # fix may not close everything it cannot prove open.
    {
        my ( $fresh, $repo, $cpaths, $ccfg ) = $stage->( repo_value => 'false' );
        local $ENV{HOME} = $fresh;
        chdir $repo or die "chdir $repo: $!";
        my $absent = File::Spec->catfile(
            $cpaths->home_runtime_path, 'config', 'config.json' );
        ok( !-e $absent && $ccfg->web_settings->{no_editor} == 0,
            'unreadable guard: no operator file, repo false still stands' );
        _wfile( File::Spec->catfile( $repo, '.developer-dashboard.json' ),
            qq|{"web":{"no_editor":true}}\n|, 0644 );
        is( $ccfg->web_settings->{no_editor}, 1,
            'unreadable guard: no operator file, repo true still stands' );
        $ccfg->save_global_web_settings( no_editor => 0 );
        my $editor = $ccfg->web_settings->{no_editor};
        chdir $home or die "chdir $home: $!";
        is( $editor, 0,
            'unreadable guard: a valid explicit --editor stays editable' );
    }
}

# The fail-closed read above must survive another
# project's save. The marker map is shared by every
# root, and the save stamp replaces a marker that is
# not an object with a fresh map holding the saving
# root alone - so an explicit --editor for project A
# over a corrupt shared map silently drops the very
# corruption that was keeping project B read-only,
# and B's repo false wins again. Nobody repaired
# anything; B simply opened. The contract is that B
# stays closed, not one mechanism: refusing the save
# loudly until the operator repairs the file and a
# save that somehow keeps B closed are both safe.
# A refusal is the whole-or-not-at-all save already
# pinned above, so it may leave neither the new wide
# bind nor a rewritten operator file behind. The
# guards keep the fix narrow: an absent map is still
# created, a valid entry for B survives A's save,
# and one unreadable entry for B inside a valid map
# is B's problem alone - A's save succeeds, preserves
# that entry as it stands, and B stays closed.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    require JSON::PP;
    my $json = JSON::PP->new->canonical;
    my $stage = sub {
        my $fresh = tempdir( CLEANUP => 1 );
        my %made = ( fresh => $fresh );
        for my $name (qw(a b)) {
            my $repo = File::Spec->catdir( $fresh, $name );
            _wfile( File::Spec->catfile( $repo, '.developer-dashboard',
                    'config', 'config.json' ),
                qq|{"web":{"host":"127.0.0.1","port":17890,"no_editor":false}}\n|,
                0644 );
            my $cpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
            $made{$name} = {
                repo => $repo,
                cfg  => Developer::Dashboard::Config->new(
                    files => Developer::Dashboard::FileRegistry->new( paths => $cpaths ),
                    paths => $cpaths, repo_root => $repo ),
            };
            $made{file} ||= File::Spec->catfile(
                $cpaths->home_runtime_path, 'config', 'config.json' );
        }
        return \%made;
    };
    my $read = sub {
        my ($project) = @_;
        chdir $project->{repo} or die "chdir $project->{repo}: $!";
        return $project->{cfg}->web_settings;
    };
    my $bytes = sub {
        my ($file) = @_;
        open my $fh, '<:raw', $file or die "read $file: $!";
        local $/;
        my $content = <$fh>;
        close $fh;
        return $content // '';
    };

    for my $case (
        [ 'a scalar', qq|{"web":{"no_editor_explicit":"corrupt"}}\n| ],
        [ 'null',     qq|{"web":{"no_editor_explicit":null}}\n| ],
      )
    {
        my ( $name, $corrupt ) = @{$case};
        my $made = $stage->();
        local $ENV{HOME} = $made->{fresh};
        my $open = $read->( $made->{b} );
        _wfile( $made->{file}, $corrupt, 0644 );
        my $closed = $read->( $made->{b} );
        ok( $open->{no_editor} == 0 && $closed->{no_editor} == 1
              && $closed->{host} eq '127.0.0.1' && $closed->{port} == 17890,
            "corrupt shared map premise ($name): B editable on repo false, then read-only" )
          or diag "before=$open->{no_editor} after=$closed->{no_editor}"
          . " host=$closed->{host} port=$closed->{port}";
        chdir $made->{a}{repo} or die "chdir $made->{a}{repo}: $!";
        my $saved = eval {
            $made->{a}{cfg}->save_global_web_settings(
                no_editor => 0, host => '0.0.0.0', port => 17891 );
            1;
        };
        my $error = $@ // '';
        my $b     = $read->( $made->{b} );
        ok( $b->{no_editor} == 1,
            "corrupt shared map ($name): A's explicit --editor never opens B" )
          or diag 'saved=' . ( $saved // 'undef' )
          . " error=$error B no_editor=$b->{no_editor}"
          . ' operator=' . $bytes->( $made->{file} );
        my $a = $read->( $made->{a} );
        ok( $saved
              || ( $error =~ /\S/ && $bytes->( $made->{file} ) eq $corrupt
                && $a->{host} eq '127.0.0.1' && $a->{port} == 17890 ),
            "corrupt shared map ($name): a refused save is loud and leaves file and bind standing" )
          or diag "error=$error host=$a->{host} port=$a->{port}"
          . ' operator=' . $bytes->( $made->{file} );
        ok( $a->{no_editor} == ( $saved ? 0 : 1 ),
            "corrupt shared map ($name): A's choice stands only if its save did" )
          or diag 'saved=' . ( $saved // 'undef' ) . " A no_editor=$a->{no_editor}";
        chdir $home or die "chdir $home: $!";
    }

    # Guards, each in its own home so no cell inherits
    # another cell's map.
    {
        my $made = $stage->();
        local $ENV{HOME} = $made->{fresh};
        _wfile( $made->{file}, qq|{"web":{}}\n|, 0644 );
        is( $read->( $made->{b} )->{no_editor}, 0,
            'absent map premise: B editable on repo false' );
        chdir $made->{a}{repo} or die "chdir $made->{a}{repo}: $!";
        $made->{a}{cfg}->save_global_web_settings( no_editor => 1 );
        my $a = $read->( $made->{a} );
        my $b = $read->( $made->{b} );
        chdir $home or die "chdir $home: $!";
        ok( $a->{no_editor} == 1 && $b->{no_editor} == 0
              && $bytes->( $made->{file} ) =~ /no_editor_explicit/,
            'absent map guard: the save creates it, A closed, B untouched' )
          or diag "A=$a->{no_editor} B=$b->{no_editor}"
          . ' operator=' . $bytes->( $made->{file} );
    }
    {
        my $made = $stage->();
        local $ENV{HOME} = $made->{fresh};
        chdir $made->{b}{repo} or die "chdir $made->{b}{repo}: $!";
        $made->{b}{cfg}->save_global_web_settings( no_editor => 1 );
        is( $read->( $made->{b} )->{no_editor}, 1,
            'valid map premise: B read-only by its saved choice over repo false' );
        chdir $made->{a}{repo} or die "chdir $made->{a}{repo}: $!";
        $made->{a}{cfg}->save_global_web_settings( no_editor => 0 );
        my $a = $read->( $made->{a} );
        my $b = $read->( $made->{b} );
        chdir $home or die "chdir $home: $!";
        ok( $a->{no_editor} == 0 && $b->{no_editor} == 1,
            'valid map guard: A gets its choice and B entry survives' )
          or diag "A=$a->{no_editor} B=$b->{no_editor}"
          . ' operator=' . $bytes->( $made->{file} );
    }
    {
        my $made = $stage->();
        local $ENV{HOME} = $made->{fresh};
        chdir $made->{b}{repo} or die "chdir $made->{b}{repo}: $!";
        $made->{b}{cfg}->save_global_web_settings( no_editor => 1 );
        my $cfg = $json->decode( $bytes->( $made->{file} ) );
        my ($b_key) = keys %{ $cfg->{web}{no_editor_explicit} };
        die 'premise lost: no single B entry to corrupt'
          if !defined $b_key
          || keys %{ $cfg->{web}{no_editor_explicit} } != 1;
        $cfg->{web}{no_editor_explicit}{$b_key} = 'corrupt';
        _wfile( $made->{file}, $json->encode($cfg) . "\n", 0644 );
        is( $read->( $made->{b} )->{no_editor}, 1,
            'unreadable B entry premise: valid map, B read-only over repo false' );
        chdir $made->{a}{repo} or die "chdir $made->{a}{repo}: $!";
        my $saved = eval {
            $made->{a}{cfg}->save_global_web_settings( no_editor => 0 );
            1;
        };
        my $error = $@ // '';
        my $a     = $read->( $made->{a} );
        my $b     = $read->( $made->{b} );
        my $kept  = $json->decode( $bytes->( $made->{file} ) );
        chdir $home or die "chdir $home: $!";
        ok( $saved && $a->{no_editor} == 0 && $b->{no_editor} == 1
              && ( $kept->{web}{no_editor_explicit}{$b_key} // '' ) eq 'corrupt',
            'unreadable B entry guard: A save succeeds, entry preserved, B still closed' )
          or diag 'saved=' . ( $saved // 'undef' )
          . " error=$error A=$a->{no_editor} B=$b->{no_editor}"
          . ' operator=' . $bytes->( $made->{file} );
    }
}

# No-flag reuse across projects (Ryan's ruling, 18 Dec
# 2026): a plain serve must not reuse another project's
# editable listener when the caller project is read-only.
# The explicit cells above refuse a recorded different
# project only when a flag is given; with no flag the
# preflight judges the config directory alone, the shared
# root matches, and start_web returns the standing pid as
# success. Per-project markers are what make the mismatch
# possible: B locked itself down before A ever started,
# A serves editable under the same HOME and
# DEVELOPER_DASHBOARD_CONFIGS, and B's flagless restart -
# the ordinary way back in - is handed A's editable
# listener with a success JSON, no race needed. The
# caller's read-only is judged by both of its sources, a
# saved choice over repo false and a repo true with no
# choice at all, so a fix reading only the marker map
# still reds. Guards pin the boundary the ruling leaves
# standing: an editable caller still reuses plainly, and
# the listener's own project, once read-only itself,
# still reuses with no flag, so refusing every plain
# reuse or every read-only serve fails. A recorded
# read-only listener for another project is deliberately
# unjudged: refusing it too is fail-safe and the ruling
# names the editable listener, so no cell prescribes
# reading the other project's mode. State is written by
# the product's own start_web at the established seams,
# exactly as the explicit other-project block above, and
# every serve is the real CLI against the socket this
# process really holds.
{
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
    ) or die "listen: $!";
    my $port = $sock->sockport;
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $fresh   = tempdir( CLEANUP => 1 );
    my $configs = File::Spec->catdir( $fresh, 'configs' );
    my %proj = map { $_ => File::Spec->catdir( $fresh, "proj-$_" ) }
      qw(a b c d);
    make_path( $configs,
        map { File::Spec->catdir( $_, '.git' ) } values %proj );
    _wfile( File::Spec->catfile( $configs, 'config.json' ),
        qq|{"collectors":[{"name":"housekeeper","disable":1}]}\n|, 0644 );
    _wfile( File::Spec->catfile( $proj{a}, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":false}}\n|, 0644 );
    _wfile( File::Spec->catfile( $proj{b}, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":false}}\n|, 0644 );
    _wfile( File::Spec->catfile( $proj{c}, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":true}}\n|, 0644 );
    local $ENV{HOME} = $fresh;
    local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $configs;
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my $cfg_for = sub {
        my ($proj) = @_;
        chdir $proj or die "chdir $proj: $!";
        return Developer::Dashboard::Config->new(
            files => $ffiles, paths => $fpaths, repo_root => $proj );
    };
    my $choice = sub { return $cfg_for->( $_[0] )->web_settings->{no_editor} };
    # B locks itself down first, before any listener
    # stands, so its saved choice is honestly in force and
    # no preflight could have refused it.
    $cfg_for->( $proj{b} )->save_global_web_settings( no_editor => 1 );
    my $fconfig  = $cfg_for->( $proj{a} );
    my $fmanager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app_builder must not be reached\n" },
        config => $fconfig, files => $ffiles, paths => $fpaths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $fpaths ),
            config => $fconfig, files => $ffiles, paths => $fpaths ),
    );
    my ( $started, $start_error );
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_ps_processes =
          sub { return () };
        local *Developer::Dashboard::RuntimeManager::_windows_background_web_command =
          sub { return ('perl.exe') };
        local *Developer::Dashboard::RuntimeManager::_background_web_command =
          sub { return ('perl') };
        local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
          sub { return $$ };
        local *Developer::Dashboard::GoRoutine::spawn = sub { return $$ };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
          sub { return ($$) };
        local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
          sub { return { $$ => ['127.0.0.1'] } };
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_configured_websocket_port =
          sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
          sub { return 1 };
        $started = eval {
            $fmanager->start_web( host => '127.0.0.1', port => $port,
                workers => 1, ssl => 0 );
        };
        $start_error = $@ // '';
    }
    my $seen = $fmanager->running_web;
    ok( defined $started && $started == $$ && $seen && $seen->{pid} == $$
          && defined $seen->{project_root}
          && $choice->( $proj{a} ) == 0 && $choice->( $proj{b} ) == 1
          && $choice->( $proj{c} ) == 1 && $choice->( $proj{d} ) == 0,
        'no-flag premise: recorded listener for editable A; B read-only by saved choice, C by repo, D editable' )
      or diag "started=" . ( $started // 'undef' ) . " error=$start_error";
    my $serve_plain = sub {
        my ($proj) = @_;
        chdir $proj or die "chdir $proj: $!";
        my ( $out, $err, $exit ) = _bounded_capture {
            system( $^X,
                '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
                '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
                '-I' . File::Spec->catdir( $repo, 'lib' ),
                File::Spec->catfile( $repo, 'bin', 'd2' ),
                'serve',
                '--workers', 1, '--port', $port, '--host', '127.0.0.1' );
        };
        return ( $out, $err, $exit );
    };
    my ( $out, $err, $exit ) = $serve_plain->( $proj{b} );
    ok( $exit != 0
          && "$out$err" =~ /already running/i
          && "$out$err" =~ /project|read-only|no-editor|editor|scope/i
          && $out !~ /"pid"\s*:/,
        'no-flag serve from a read-only project refuses another project editable listener, no success JSON' )
      or diag "exit=$exit out=$out err=$err";
    ( $out, $err, $exit ) = $serve_plain->( $proj{c} );
    ok( $exit != 0
          && "$out$err" =~ /already running/i
          && "$out$err" =~ /project|read-only|no-editor|editor|scope/i
          && $out !~ /"pid"\s*:/,
        'no-flag serve read-only by repo value alone refuses the same listener' )
      or diag "exit=$exit out=$out err=$err";
    $seen = $fmanager->running_web;
    ok( $seen && $seen->{pid} == $$
          && $choice->( $proj{a} ) == 0 && $choice->( $proj{b} ) == 1
          && $choice->( $proj{c} ) == 1,
        'refused no-flag serves: listener untouched, every choice stands' );
    ( $out, $err, $exit ) = $serve_plain->( $proj{d} );
    ok( $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/,
        'guard: an editable caller still reuses plainly with no flag' )
      or diag "exit=$exit out=$out err=$err";
    # The listener's own project turning read-only is the
    # other side of the boundary: its flagless restart
    # must still reuse, or the fix has refused read-only
    # serves instead of the cross-project mismatch.
    $cfg_for->( $proj{a} )->save_global_web_settings( no_editor => 1 );
    is( $choice->( $proj{a} ), 1,
        'same-project premise: A itself now read-only over repo false' );
    ( $out, $err, $exit ) = $serve_plain->( $proj{a} );
    ok( $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/
          && $choice->( $proj{a} ) == 1,
        'guard: read-only own project still reuses its listener with no flag' )
      or diag "exit=$exit out=$out err=$err";
    chdir $home or die "chdir $home: $!";
    close $sock;
}

# Unconfirmed listener, read-only caller, no flag
# (Ryan's ruling, 18 Dec 2026, extending the no-flag
# cross-project cells above): a listener recording no
# project_root cannot be told from another project's
# editable listener, so a caller whose own full web
# settings are read-only must refuse it flaglessly too,
# not report success against a scope nobody proved.
# Both unconfirmed shapes are judged, because a fix
# keyed only on a defined-but-different project_root,
# or only on the missing config directory, leaves the
# other open: bare legacy state carrying neither field,
# read-only by a saved choice over repo false; and
# config-only state naming this very config directory
# but no project, read-only by repo value alone with
# no marker at all, so the caller's mode must come
# from its full web settings, never the marker map.
# The boundary guards stand in the same shapes: an
# editable caller still reuses the config-only
# listener plainly here, as the bare-shape editable
# guard above already proves, and the refused serves
# leave listener and choice standing. Driven through
# the real CLI against the socket this process holds,
# housekeeper disabled, state written through the
# product's own writer exactly as the unconfirmed
# explicit block above; the saved choice is committed
# before any state stands, so no preflight could have
# refused it.
{
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
    ) or die "listen: $!";
    my $port = $sock->sockport;
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $serve = sub {
        my (%case) = @_;
        my $fresh = tempdir( CLEANUP => 1 );
        my $configs = File::Spec->catdir( $fresh, 'configs' );
        my $proj    = File::Spec->catdir( $fresh, 'proj' );
        make_path( $configs, File::Spec->catdir( $proj, '.git' ) );
        _wfile( File::Spec->catfile( $configs, 'config.json' ),
            qq|{"collectors":[{"name":"housekeeper","disable":1}]}\n|, 0644 );
        _wfile( File::Spec->catfile( $proj, '.developer-dashboard.json' ),
            $case{repo_true}
            ? qq|{"web":{"no_editor":true}}\n|
            : qq|{"web":{"no_editor":false}}\n|, 0644 );
        local $ENV{HOME} = $fresh;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $configs;
        delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
        my $fpaths  = Developer::Dashboard::PathRegistry->new( home => $fresh );
        my $ffiles  = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
        my $mkconfig = sub {
            return Developer::Dashboard::Config->new(
                files => $ffiles, paths => $fpaths, repo_root => $proj );
        };
        chdir $proj or die "chdir $proj: $!";
        $mkconfig->()->save_global_web_settings( no_editor => 1 )
          if $case{saved};
        my $before  = $mkconfig->()->web_settings->{no_editor};
        my $fconfig = $mkconfig->();
        my $fmanager = Developer::Dashboard::RuntimeManager->new(
            app_builder => sub { die "app_builder must not be reached\n" },
            config => $fconfig, files => $ffiles, paths => $fpaths,
            runner => Developer::Dashboard::CollectorRunner->new(
                collectors => Developer::Dashboard::Collector->new( paths => $fpaths ),
                config => $fconfig, files => $ffiles, paths => $fpaths ),
        );
        my %state = ( host => '127.0.0.1', port => $port, workers => 1,
            ssl => 0, status => 'running', pid => $$,
            _identity_fields( $fmanager, $$ ) );
        $state{config_root} = $fpaths->config_root if $case{config_only};
        $fmanager->_write_web_state( \%state );
        $ffiles->write( 'web_pid', "$$\n" );
        my $seen = $fmanager->running_web;
        my ( $out, $err, $exit ) = _bounded_capture {
            system( $^X,
                '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
                '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
                '-I' . File::Spec->catdir( $repo, 'lib' ),
                File::Spec->catfile( $repo, 'bin', 'd2' ),
                'serve',
                '--workers', 1, '--port', $port, '--host', '127.0.0.1' );
        };
        my $after   = $mkconfig->()->web_settings->{no_editor};
        my $standing = $fmanager->running_web;
        chdir $home or die "chdir $home: $!";
        return ( $seen, $before, $out, $err, $exit, $after, $standing );
    };

    my ( $seen, $before, $out, $err, $exit, $after, $standing ) =
      $serve->( saved => 1 );
    ok( $seen && $seen->{pid} == $$ && !defined $seen->{project_root}
          && !defined $seen->{config_root} && $before == 1,
        'unconfirmed no-flag premise: bare legacy listener, caller read-only by saved choice over repo false' );
    ok( $exit != 0
          && "$out$err" =~ /already running/i
          && "$out$err" =~ /project|read-only|no-editor|editor|scope|unconfirmed/i
          && $out !~ /"pid"\s*:/,
        'no-flag serve from a read-only project refuses a bare unconfirmed listener, no success JSON' )
      or diag "exit=$exit out=$out err=$err";
    ok( $standing && $standing->{pid} == $$ && $after == 1
          && !defined $standing->{project_root}
          && !defined $standing->{config_root},
        'refused bare unconfirmed serve: listener untouched and still unconfirmed, saved choice stands' )
      or diag 'project=' . ( $standing->{project_root} // 'absent' )
      . ' config=' . ( $standing->{config_root} // 'absent' );

    ( $seen, $before, $out, $err, $exit, $after, $standing ) =
      $serve->( config_only => 1, repo_true => 1 );
    ok( $seen && $seen->{pid} == $$ && !defined $seen->{project_root}
          && defined $seen->{config_root} && $before == 1,
        'config-only no-flag premise: this config directory, no project recorded, caller read-only by repo alone' );
    ok( $exit != 0
          && "$out$err" =~ /already running/i
          && "$out$err" =~ /project|read-only|no-editor|editor|scope|unconfirmed/i
          && $out !~ /"pid"\s*:/,
        'no-flag serve read-only by repo value alone refuses config-only, project-unconfirmed state' )
      or diag "exit=$exit out=$out err=$err";
    ok( $standing && $standing->{pid} == $$ && $after == 1
          && !defined $standing->{project_root}
          && defined $standing->{config_root}
          && $standing->{config_root} eq $seen->{config_root},
        'refused config-only serve: listener untouched, project still unconfirmed, repo read-only stands' )
      or diag 'project=' . ( $standing->{project_root} // 'absent' )
      . ' config=' . ( $standing->{config_root} // 'absent' )
      . ' seen=' . ( $seen->{config_root} // 'absent' );

    ( $seen, $before, $out, $err, $exit, $after, $standing ) =
      $serve->( config_only => 1 );
    ok( $seen && !defined $seen->{project_root} && $before == 0
          && $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/ && $after == 0,
        'guard: an editable caller still reuses the config-only listener plainly with no flag' )
      or diag "exit=$exit out=$out err=$err after=$after";
    close $sock;
}

# Reviewer round at 53e87547 (CodeRabbit 6411729920).
# A saved choice whose value is not a boolean at all
# must fail closed like every other unreadable shape:
# an empty string passes the shape checks, converts to
# 0, and merged() applies it as an explicit --editor
# over anything. Valid 0, 1, false and true keep their
# meanings, so the fix may not close a real choice.
# And the fail-closed read must survive an unrelated
# save: a non-object operator web answers read-only,
# but a plain bind or workers save that writes that
# same file replaces web with a fresh object carrying
# no marker, opening the project nobody repaired.
# Ordinary writes to a separate project file, and a
# web that is simply absent, stay ordinary.
# Finally the interrupted split save, judged by its
# safety contract only: a process stopped between the
# two files of an explicit save may leave the old pair
# or the new pair, never the new wide bind editable
# after a --no-editor, and never the old wide bind
# editable after a --editor to a narrow one. That is
# cheap to hold by direction (policy first when
# closing, bind first when opening) or by durable
# intent; the pin prescribes neither. The stop is
# staged in a child that exits hard immediately after
# the first atomic file replacement of the save, so
# no exception handler or rollback can run.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    require JSON::PP;
    my $json = JSON::PP->new->canonical;
    my $bytes = sub {
        my ($file) = @_;
        open my $fh, '<:raw', $file or die "read $file: $!";
        local $/;
        my $content = <$fh>;
        close $fh;
        return $content // '';
    };
    my $stage = sub {
        my (%opts) = @_;
        my $fresh = tempdir( CLEANUP => 1 );
        my $repo  = File::Spec->catdir( $fresh, 'repo' );
        if ( $opts{layer} ) {
            _wfile( File::Spec->catfile( $repo, '.developer-dashboard',
                    'config', 'config.json' ), $opts{layer}, 0644 );
        }
        else {
            _wfile( File::Spec->catfile( $repo, '.developer-dashboard.json' ),
                qq|{"web":{"no_editor":false}}\n|, 0644 );
        }
        my $cpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
        my $ccfg   = Developer::Dashboard::Config->new(
            files => Developer::Dashboard::FileRegistry->new( paths => $cpaths ),
            paths => $cpaths, repo_root => $repo );
        my $file = File::Spec->catfile(
            $cpaths->home_runtime_path, 'config', 'config.json' );
        $ENV{HOME} = $fresh;
        chdir $repo or die "chdir $repo: $!";
        return ( $fresh, $repo, $cpaths, $ccfg, $file );
    };

    # Malformed saved values.
    {
        my ( $fresh, $repo, $cpaths, $ccfg, $file ) = $stage->();
        $ccfg->save_global_web_settings( no_editor => 1 );
        is( $ccfg->web_settings->{no_editor}, 1,
            'malformed value premise: saved --no-editor in force over repo false' );
        my $set_value = sub {
            my ($value) = @_;
            my $cfg = $json->decode( $bytes->($file) );
            my @keys = keys %{ $cfg->{web}{no_editor_explicit} };
            die 'premise lost: marker map is not one entry' if @keys != 1;
            $cfg->{web}{no_editor_explicit}{ $keys[0] } = { no_editor => $value };
            _wfile( $file, $json->encode($cfg) . "\n", 0644 );
            my $settings = eval { $ccfg->web_settings };
            return $settings ? $settings->{no_editor} : 'died';
        };
        my $empty = $set_value->('');
        ok( $empty eq 'died' || $empty == 1,
            'an empty-string saved choice fails closed, never an explicit --editor' )
          or diag "empty string read as no_editor=$empty";
        my $word = $set_value->('banana');
        my $two  = $set_value->(2);
        ok( ( $word eq 'died' || $word == 1 ) && ( $two eq 'died' || $two == 1 ),
            'other malformed saved values stay closed too, never dropped to the repo' )
          or diag "banana=$word two=$two";
        my @more = map { $set_value->($_) } ( '0', -1, [], {} );
        ok( ( grep { $_ eq 'died' || $_ == 1 } @more ) == @more,
            'a string zero, a negative, an array and an object saved choice all fail closed too' )
          or diag 'values=' . join( ',', @more );
        my $false = $set_value->( JSON::PP::false() );
        my $zero  = $set_value->(0);
        my $true  = $set_value->( JSON::PP::true() );
        my $one   = $set_value->(1);
        ok( $false ne 'died' && $zero ne 'died' && $true ne 'died' && $one ne 'died'
              && $false == 0 && $zero == 0 && $true == 1 && $one == 1,
            'valid boolean guard: false, 0, true and 1 keep their exact meanings' )
          or diag "false=$false zero=$zero true=$true one=$one";
    }

    # Unrelated saves over a fail-closed operator web.
    for my $case (
        [ 'bind', sub { $_[0]->save_global_web_settings( host => '0.0.0.0', port => 17891 ) } ],
        [ 'workers', sub { $_[0]->save_global_web_workers(3) } ],
      )
    {
        my ( $name, $save ) = @{$case};
        my ( $fresh, $repo, $cpaths, $ccfg, $file ) = $stage->();
        my $corrupt = qq|{"web":[]}\n|;
        _wfile( $file, $corrupt, 0644 );
        is( $ccfg->web_settings->{no_editor}, 1,
            "unrelated $name premise: non-object operator web reads read-only over repo false" );
        my $saved = eval { $save->($ccfg); 1 };
        my $error = $@ // '';
        my $after = eval { $ccfg->web_settings };
        ok( !$after || $after->{no_editor} == 1,
            "an unrelated $name save never erases the fail-closed operator web" )
          or diag 'saved=' . ( $saved // 'undef' )
          . " error=$error no_editor=$after->{no_editor}"
          . ' operator=' . $bytes->($file);
        ok( $saved || ( $error =~ /\S/ && $bytes->($file) eq $corrupt ),
            "unrelated $name: a refused save is loud and leaves the file standing" )
          or diag "error=$error operator=" . $bytes->($file);
    }
    {
        my ( $fresh, $repo, $cpaths, $ccfg, $file ) = $stage->();
        _wfile( $file, "{}\n", 0644 );
        $ccfg->save_global_web_settings( host => '0.0.0.0', port => 17891 );
        $ccfg->save_global_web_workers(3);
        my $after = $ccfg->web_settings;
        ok( $after->{host} eq '0.0.0.0' && $after->{port} == 17891
              && $after->{workers} == 3 && $after->{no_editor} == 0,
            'absent web guard: ordinary bind and workers saves still initialise it' )
          or diag "host=$after->{host} port=$after->{port} workers=$after->{workers}";
    }
    {
        my ( $fresh, $repo, $cpaths, $ccfg, $file ) = $stage->(
            layer => qq|{"web":{"host":"127.0.0.1","port":17890,"no_editor":false}}\n| );
        _wfile( $file, qq|{"web":[]}\n|, 0644 );
        is( $ccfg->web_settings->{no_editor}, 1,
            'separate file premise: layer active, operator web still fails closed' );
        my $saved = eval {
            $ccfg->save_global_web_settings( host => '0.0.0.0', port => 17891 );
            $ccfg->save_global_web_workers(3);
            1;
        };
        my $error = $@ // '';
        my $after = $ccfg->web_settings;
        ok( $saved && $after->{host} eq '0.0.0.0' && $after->{port} == 17891
              && $after->{workers} == 3 && $after->{no_editor} == 1
              && $bytes->($file) eq qq|{"web":[]}\n|,
            'separate file guard: project writes stay ordinary and the operator stays closed' )
          or diag "error=$error host=$after->{host} port=$after->{port}"
          . " workers=$after->{workers} no_editor=$after->{no_editor}";
    }

    # The interrupted split save, both directions.
    my $root = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $script = File::Spec->catfile( tempdir( CLEANUP => 1 ), 'interrupt.pl' );
    _wfile( $script, <<'CHILD', 0644 );
use strict;
use warnings;
use IO::Handle ();
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
my ( $fresh, $repo, $no_editor, $host, $port ) = @ARGV;
$ENV{HOME} = $fresh;
delete $ENV{DEVELOPER_DASHBOARD_CONFIGS};
delete $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
chdir $repo or die "chdir $repo: $!";
my $paths = Developer::Dashboard::PathRegistry->new( home => $fresh );
my $cfg   = Developer::Dashboard::Config->new(
    files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    paths => $paths, repo_root => $repo );
my $orig   = \&Developer::Dashboard::Config::_write_json_atomic;
my $writes = 0;
no warnings 'redefine';
*Developer::Dashboard::Config::_write_json_atomic = sub {
    my $result = $orig->(@_);
    if ( ++$writes == 1 ) {
        print "INTERRUPTED\n";
        STDOUT->flush;
        require POSIX;
        POSIX::_exit(9);
    }
    return $result;
};
$cfg->save_global_web_settings(
    no_editor => $no_editor + 0, host => $host, port => $port + 0 );
print "COMPLETED\n";
CHILD
    my $interrupt = sub {
        my ( $fresh, $repo, $no_editor, $host, $port ) = @_;
        return _bounded_capture {
            system( $^X,
                '-I' . File::Spec->catdir( $root, 'blib', 'lib' ),
                '-I' . File::Spec->catdir( $root, 'blib', 'arch' ),
                '-I' . File::Spec->catdir( $root, 'lib' ),
                $script, $fresh, $repo, $no_editor, $host, $port );
        };
    };
    {
        my ( $fresh, $repo, $cpaths, $ccfg, $file ) = $stage->(
            layer => qq|{"web":{"host":"127.0.0.1","port":17890,"no_editor":false}}\n| );
        _wfile( $file, "{}\n", 0644 );
        my $standing = $ccfg->web_settings;
        my ( $out, $err, $exit ) = $interrupt->( $fresh, $repo, 1, '0.0.0.0', 17891 );
        ok( $standing->{host} eq '127.0.0.1' && $standing->{no_editor} == 0
              && $out =~ /INTERRUPTED/ && $out !~ /COMPLETED/ && $exit != 0,
            'interrupted --no-editor premise: narrow and editable, stopped mid-save' )
          or diag "exit=$exit out=$out err=$err";
        my $after = eval { $ccfg->web_settings };
        ok( !$after || $after->{no_editor} == 1 || $after->{host} eq '127.0.0.1',
            'an interrupted --no-editor never leaves the new wide bind editable' )
          or diag "host=$after->{host} port=$after->{port} no_editor=$after->{no_editor}";
    }
    {
        my ( $fresh, $repo, $cpaths, $ccfg, $file ) = $stage->(
            layer => qq|{"web":{"host":"0.0.0.0","port":17891,"no_editor":false}}\n| );
        _wfile( $file, "{}\n", 0644 );
        $ccfg->save_global_web_settings( no_editor => 1 );
        my $standing = $ccfg->web_settings;
        my ( $out, $err, $exit ) = $interrupt->( $fresh, $repo, 0, '127.0.0.1', 17890 );
        ok( $standing->{host} eq '0.0.0.0' && $standing->{no_editor} == 1
              && $out =~ /INTERRUPTED/ && $out !~ /COMPLETED/ && $exit != 0,
            'interrupted --editor premise: wide and read-only, stopped mid-save' )
          or diag "exit=$exit out=$out err=$err";
        my $after = eval { $ccfg->web_settings };
        ok( !$after || $after->{no_editor} == 1 || $after->{host} eq '127.0.0.1',
            'an interrupted --editor never leaves the old wide bind editable' )
          or diag "host=$after->{host} port=$after->{port} no_editor=$after->{no_editor}";
    }
    $ENV{HOME} = $home;
    chdir $home or die "chdir $home: $!";
}

# Reviewer round at 1029fe28 (CodeRabbit 6412650026).
# The major: a confirmed same-project listener on a
# wider address under repo read-only, and a serve asking
# for a narrower address with explicit --editor. Today
# the CLI publishes the new bind and the editable marker
# before RuntimeManager acts, the old listener still owns
# its socket and reads the marker live, and the new start
# can then fail on contention - the wider endpoint is
# reopened even though the new bind never started. Ryan's
# cheapest safe contract: refuse the combined opening
# transition while the listener is live, committing
# nothing; stop first, then serve. The endpoint is the
# mismatch that matters, not the host spelling alone -
# a port-only change reopens the same socket - though
# only the narrowing history is staged, since a free
# second port would start a real server in the red state.
# Same-endpoint explicit choices stay ordinary, as the
# standing own-project and symlink guards above prove,
# so the fix may not refuse every explicit choice beside
# a live listener. The socket this process holds is the
# contended port, state through the product's own writer
# naming this project and config root, the serve the real
# CLI, and the stability polls cut so the red state fails
# fast instead of polling a held port.
{
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
    ) or die "listen: $!";
    my $port  = $sock->sockport;
    my $repo  = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $fresh = tempdir( CLEANUP => 1 );
    my $configs = File::Spec->catdir( $fresh, 'configs' );
    my $proj    = File::Spec->catdir( $fresh, 'proj' );
    make_path( $configs, File::Spec->catdir( $proj, '.git' ) );
    _wfile( File::Spec->catfile( $configs, 'config.json' ),
        qq|{"collectors":[{"name":"housekeeper","disable":1}],|
          . qq|"web":{"host":"0.0.0.0","port":$port,"workers":1}}\n|, 0644 );
    _wfile( File::Spec->catfile( $proj, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":true}}\n|, 0644 );
    local $ENV{HOME} = $fresh;
    local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $configs;
    local $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS} = 2;
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ffiles = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
    my $mkconfig = sub {
        return Developer::Dashboard::Config->new(
            files => $ffiles, paths => $fpaths, repo_root => $proj );
    };
    chdir $proj or die "chdir $proj: $!";
    my $fconfig  = $mkconfig->();
    my $fmanager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app_builder must not be reached\n" },
        config => $fconfig, files => $ffiles, paths => $fpaths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $fpaths ),
            config => $fconfig, files => $ffiles, paths => $fpaths ),
    );
    $fmanager->_write_web_state( {
        host => '0.0.0.0', port => $port, workers => 1, ssl => 0,
        status => 'running', pid => $$,
        _identity_fields( $fmanager, $$ ),
        config_root  => $fpaths->config_root,
        project_root => $fmanager->_project_identity,
        # A modern record, policy source included, so
        # this cell keeps judging the live transition
        # itself, not the legacy refusal below.
        editor_policy_files => $fmanager->_editor_policy_files,
    } );
    $ffiles->write( 'web_pid', "$$\n" );
    my $seen   = $fmanager->running_web;
    my $before = $mkconfig->()->web_settings;
    ok( $seen && $seen->{pid} == $$ && $seen->{host} eq '0.0.0.0'
          && defined $seen->{project_root} && defined $seen->{config_root}
          && $before->{no_editor} == 1 && $before->{host} eq '0.0.0.0',
        'live wider premise: confirmed own-project listener on 0.0.0.0, repo read-only, no marker' )
      or diag 'seen=' . ( $seen ? "$seen->{host}:$seen->{port} pid=$seen->{pid}" : 'undef' )
      . " no_editor=$before->{no_editor} host=$before->{host}";
    my ( $out, $err, $exit ) = _bounded_capture {
        system( $^X,
            '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
            '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
            '-I' . File::Spec->catdir( $repo, 'lib' ),
            File::Spec->catfile( $repo, 'bin', 'd2' ),
            'serve', '--editor',
            '--workers', 1, '--port', $port, '--host', '127.0.0.1' );
    };
    my $after = $mkconfig->()->web_settings;
    ok( $exit != 0
          && "$out$err" =~ /already running|still running|live|stop it/i
          && "$out$err" =~ /editor|bind|address|endpoint|host/i
          && $out !~ /"pid"\s*:/,
        'explicit --editor to a narrower bind is refused while the wider listener is live, no success JSON' )
      or diag "exit=$exit out=$out err=$err";
    ok( $after->{no_editor} == 1 && $after->{host} eq '0.0.0.0'
          && $after->{port} == $port,
        'refused combined transition commits nothing: still read-only on the standing wide bind' )
      or diag "no_editor=$after->{no_editor} host=$after->{host} port=$after->{port}";
    # Hostile combination, same endpoint: transport is part
    # of the transition. The standing listener is plain HTTP;
    # --editor --ssl asks for editable only over SSL, but the
    # reuse test rejects the plain listener on ssl, so the
    # marker would be published, the new start would fail on
    # contention, and the plain socket would read editable
    # live. Refuse while live, committing nothing, exactly
    # as the endpoint change. A workers-only change is not
    # judged: it carries no security property.
    my ( $sout, $serr, $sexit ) = _bounded_capture {
        system( $^X,
            '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
            '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
            '-I' . File::Spec->catdir( $repo, 'lib' ),
            File::Spec->catfile( $repo, 'bin', 'd2' ),
            'serve', '--editor', '--ssl',
            '--workers', 1, '--port', $port, '--host', '0.0.0.0' );
    };
    my $safter = $mkconfig->()->web_settings;
    ok( $sexit != 0
          && "$sout$serr" =~ /already running|still running|live|stop it/i
          && $sout !~ /"pid"\s*:/,
        'explicit --editor --ssl is refused while the plain listener is live at the same endpoint' )
      or diag "exit=$sexit out=$sout err=$serr";
    ok( $safter->{no_editor} == 1 && $safter->{host} eq '0.0.0.0'
          && $safter->{port} == $port && !$safter->{ssl},
        'refused ssl transition commits nothing: still read-only, plain, on the standing bind' )
      or diag "no_editor=$safter->{no_editor} host=$safter->{host} port=$safter->{port} ssl=$safter->{ssl}";
    ok( !-e File::Spec->catdir( $fpaths->home_runtime_path, 'certs' ),
        'refused ssl transition mints nothing: no certificate directory stands after it' );
    # The reverse, restaged whole so the cells above can
    # never cascade into it: a listener recorded over SSL,
    # repo read-only, no marker, and --editor --no-ssl at
    # the same endpoint. Editable only in the clear is the
    # same combined transition with the transport turned
    # round, and the standing socket reads the marker live
    # either way.
    _wfile( File::Spec->catfile( $configs, 'config.json' ),
        qq|{"collectors":[{"name":"housekeeper","disable":1}],|
          . qq|"web":{"host":"0.0.0.0","port":$port,"workers":1,"ssl":true}}\n|, 0644 );
    $fmanager->_write_web_state( {
        host => '0.0.0.0', port => $port, workers => 1, ssl => 1,
        status => 'running', pid => $$,
        _identity_fields( $fmanager, $$ ),
        config_root  => $fpaths->config_root,
        project_root => $fmanager->_project_identity,
        editor_policy_files => $fmanager->_editor_policy_files,
    } );
    $ffiles->write( 'web_pid', "$$\n" );
    my $rbefore = $mkconfig->()->web_settings;
    ok( $rbefore->{no_editor} == 1 && $rbefore->{ssl},
        'reverse ssl premise: read-only over a recorded SSL listener, no marker' )
      or diag "no_editor=$rbefore->{no_editor} ssl=$rbefore->{ssl}";
    my ( $rout, $rerr, $rexit ) = _bounded_capture {
        system( $^X,
            '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
            '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
            '-I' . File::Spec->catdir( $repo, 'lib' ),
            File::Spec->catfile( $repo, 'bin', 'd2' ),
            'serve', '--editor', '--no-ssl',
            '--workers', 1, '--port', $port, '--host', '0.0.0.0' );
    };
    my $rafter = $mkconfig->()->web_settings;
    ok( $rexit != 0
          && "$rout$rerr" =~ /already running|still running|live|stop it/i
          && $rout !~ /"pid"\s*:/,
        'explicit --editor --no-ssl is refused while the SSL listener is live at the same endpoint' )
      or diag "exit=$rexit out=$rout err=$rerr";
    ok( $rafter->{no_editor} == 1 && $rafter->{host} eq '0.0.0.0'
          && $rafter->{port} == $port && $rafter->{ssl},
        'refused reverse ssl transition commits nothing: still read-only, over SSL, on the standing bind' )
      or diag "no_editor=$rafter->{no_editor} host=$rafter->{host} port=$rafter->{port} ssl=$rafter->{ssl}";
    chdir $home or die "chdir $home: $!";
    close $sock;
}

# The rest of the same round. A top-level non-object
# operator config fails closed on read, but JSON null
# decodes to undef and every read-modify-write autovivifies
# or merges it into a fresh hash with no marker, opening
# the project nobody repaired - bind, workers, defaults
# and alias saves all ride the one writable loader, so
# all four are judged, and a genuinely absent file stays
# ordinary. A saved number that rounds to zero in the
# decoder (1e-400) is not the number 0 the operator
# wrote and must stay closed, never an --editor; exotic
# exact-zero spellings are deliberately unjudged, so a
# strict token fix and a bignum fix both pass. And when
# the policy-first closing save lands the read-only
# marker but the layered bind write fails, the error must
# say both halves, or the operator retries blind.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    require JSON::PP;
    my $json  = JSON::PP->new->canonical;
    my $bytes = sub {
        my ($file) = @_;
        open my $fh, '<:raw', $file or die "read $file: $!";
        local $/;
        my $content = <$fh>;
        close $fh;
        return $content // '';
    };
    my $stage = sub {
        my (%opts) = @_;
        my $fresh = tempdir( CLEANUP => 1 );
        my $repo  = File::Spec->catdir( $fresh, 'repo' );
        if ( $opts{layer} ) {
            _wfile( File::Spec->catfile( $repo, '.developer-dashboard',
                    'config', 'config.json' ), $opts{layer}, 0644 );
        }
        else {
            _wfile( File::Spec->catfile( $repo, '.developer-dashboard.json' ),
                qq|{"web":{"no_editor":false}}\n|, 0644 );
        }
        my $cpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
        my $ccfg   = Developer::Dashboard::Config->new(
            files => Developer::Dashboard::FileRegistry->new( paths => $cpaths ),
            paths => $cpaths, repo_root => $repo );
        my $file = File::Spec->catfile(
            $cpaths->home_runtime_path, 'config', 'config.json' );
        $ENV{HOME} = $fresh;
        chdir $repo or die "chdir $repo: $!";
        return ( $fresh, $repo, $cpaths, $ccfg, $file );
    };

    for my $case (
        [ 'bind',     sub { $_[0]->save_global_web_settings( host => '0.0.0.0', port => 17891 ) } ],
        [ 'workers',  sub { $_[0]->save_global_web_workers(3) } ],
        [ 'defaults', sub { $_[0]->save_global_defaults( { web => { port => 17891 } } ) } ],
        [ 'path alias', sub { $_[0]->save_global_path_alias( 'probe', $_[1] ) } ],
      )
    {
        my ( $name, $save ) = @{$case};
        my ( $fresh, $repo, $cpaths, $ccfg, $file ) = $stage->();
        _wfile( $file, "null\n", 0644 );
        my $before = eval { $ccfg->web_settings };
        ok( !$before || $before->{no_editor} == 1,
            "top-level null $name premise: non-object operator config fails closed over repo false" );
        my $saved = eval { $save->( $ccfg, $repo ); 1 };
        my $error = $@ // '';
        my $after = eval { $ccfg->web_settings };
        ok( !$saved && $error =~ /\S/ && $bytes->($file) eq "null\n"
              && ( !$after || $after->{no_editor} == 1 ),
            "an unrelated $name save refuses a top-level null config loudly, bytes standing, still closed" )
          or diag 'saved=' . ( $saved // 'undef' ) . " error=$error"
          . ' no_editor=' . ( $after ? $after->{no_editor} : 'died' )
          . ' operator=' . $bytes->($file);
    }
    {
        my ( $fresh, $repo, $cpaths, $ccfg, $file ) = $stage->();
        my $saved = eval {
            $ccfg->save_global_defaults( { web => { port => 17891 } } );
            $ccfg->save_global_path_alias( 'probe', $repo );
            1;
        };
        my $error = $@ // '';
        my $after = $ccfg->web_settings;
        ok( $saved && -f $file && $after->{port} == 17891 && $after->{no_editor} == 0,
            'absent file guard: defaults and alias saves still create an ordinary config' )
          or diag "error=$error port=$after->{port} no_editor=$after->{no_editor}";
    }

    {
        my ( $fresh, $repo, $cpaths, $ccfg, $file ) = $stage->();
        $ccfg->save_global_web_settings( no_editor => 1 );
        is( $ccfg->web_settings->{no_editor}, 1,
            'rounding premise: saved --no-editor in force over repo false' );
        my $raw_value = sub {
            my ($token) = @_;
            my $cfg = $json->decode( $bytes->($file) );
            my @keys = keys %{ $cfg->{web}{no_editor_explicit} };
            die 'premise lost: marker map is not one entry' if @keys != 1;
            $cfg->{web}{no_editor_explicit}{ $keys[0] } = { no_editor => 'RAWTOKEN' };
            my $text = $json->encode($cfg);
            $text =~ s/"RAWTOKEN"/$token/ or die 'premise lost: token not placed';
            _wfile( $file, $text . "\n", 0644 );
            my $settings = eval { $ccfg->web_settings };
            return $settings ? $settings->{no_editor} : 'died';
        };
        my $tiny = $raw_value->('1e-400');
        ok( $tiny eq 'died' || $tiny == 1,
            'a saved 1e-400 that rounds to zero fails closed, never an explicit --editor' )
          or diag "1e-400 read as no_editor=$tiny";
        my $negative = $raw_value->('-1e-400');
        my $small    = $raw_value->('1e-10');
        ok( ( $negative eq 'died' || $negative == 1 )
              && ( $small eq 'died' || $small == 1 ),
            'other non-boolean numbers stay closed too, rounded or not' )
          or diag "negative=$negative small=$small";
    }

    {
        my ( $fresh, $repo, $cpaths, $ccfg, $file ) = $stage->(
            layer => qq|{"web":{"host":"127.0.0.1","port":17890,"no_editor":false}}\n| );
        _wfile( $file, "{}\n", 0644 );
        my $standing = $ccfg->web_settings;
        my $orig     = \&Developer::Dashboard::Config::_write_json_atomic;
        my $writes   = 0;
        my $saved;
        my $error;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::Config::_write_json_atomic = sub {
                die "layered write boom\n" if ++$writes == 2;
                return $orig->(@_);
            };
            $saved = eval {
                $ccfg->save_global_web_settings(
                    no_editor => 1, host => '0.0.0.0', port => 17891 );
                1;
            };
            $error = $@ // '';
        }
        my $after = $ccfg->web_settings;
        ok( $standing->{no_editor} == 0 && $writes == 2 && !$saved
              && $after->{no_editor} == 1 && $after->{host} eq '127.0.0.1',
            'policy-first premise: marker landed, layered bind write failed, read-only on the old bind' )
          or diag "writes=$writes error=$error no_editor=$after->{no_editor} host=$after->{host}";
        ok( $error =~ /read-only|no-editor|no_editor/i
              && $error =~ /took effect|in force|saved|persisted|landed|standing|applied/i
              && $error =~ /bind|layered|settings|host|port/i
              && $error =~ /fail|did not|not save|boom|unable/i,
            'the failed closing save reports both halves: read-only took effect, the bind settings did not save' )
          or diag "error=$error";
    }
    $ENV{HOME} = $home;
    chdir $home or die "chdir $home: $!";
}

# Q 6413623811 at 0e4ab467: the two web_settings reads in
# refuse_mismatched_config_listener carry no eval, so a
# malformed config throws out of the preflight. The throw
# is the fail-closed outcome, not a hole: on the CLI roads
# web_settings already ran before the preflight, and direct
# API the exception prevents the reuse or the marker save
# rather than permitting either. Q's suggested wrap is the
# actual hole - eval returning undef makes the condition
# false, so an unreadable policy would read as editable and
# the other project's listener would be handed over, or the
# live transition published. These cells lock the safe
# contract without prescribing the message: an unreadable
# policy dies loud at both reads and never returns success,
# whether the die is the config error itself or an
# eval-and-refuse that names it. Each shape first proves
# the identical call returns plainly over a valid editable
# config, so the refusal is the corruption, not the
# listener shape, and again after repair.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    my $fresh = tempdir( CLEANUP => 1 );
    my $proj  = File::Spec->catdir( $fresh, 'proj' );
    my $other = File::Spec->catdir( $fresh, 'other' );
    make_path( File::Spec->catdir( $proj, '.git' ), $other );
    _wfile( File::Spec->catfile( $proj, '.developer-dashboard.json' ),
        qq|{"web":{"no_editor":false}}\n|, 0644 );
    local $ENV{HOME} = $fresh;
    my $upaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
    my $ufiles = Developer::Dashboard::FileRegistry->new( paths => $upaths );
    my $uconfig = Developer::Dashboard::Config->new(
        files => $ufiles, paths => $upaths, repo_root => $proj );
    my $ufile = File::Spec->catfile(
        $upaths->home_runtime_path, 'config', 'config.json' );
    _wfile( $ufile, "{}\n", 0644 );
    chdir $proj or die "chdir $proj: $!";
    my $umanager = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "app_builder must not be reached\n" },
        config => $uconfig, files => $ufiles, paths => $upaths,
        runner => Developer::Dashboard::CollectorRunner->new(
            collectors => Developer::Dashboard::Collector->new( paths => $upaths ),
            config => $uconfig, files => $ufiles, paths => $upaths ),
    );
    my %base = (
        host => '0.0.0.0', port => 17892, workers => 1, ssl => 0,
        status => 'running', pid => $$,
        config_root => $upaths->config_root,
        # Modern shapes, policy source recorded, so the
        # refusal below can only be the corruption, never
        # the legacy record ruled on at the end.
        editor_policy_files => $umanager->_editor_policy_files,
    );
    my $foreign = { %base, project_root => $other };
    my $own = { %base, project_root => $umanager->_project_identity };
    my $request = { host => '127.0.0.1', port => 17892, ssl => 0, no_editor => 0 };
    my $call = sub {
        my ($which) = @_;
        my $ok = eval {
            $which eq 'foreign'
              ? $umanager->refuse_mismatched_config_listener($foreign)
              : $umanager->refuse_mismatched_config_listener( $own, 1, $request );
            1;
        };
        return ( $ok, $@ // '' );
    };
    my ( $fok, $ferr ) = $call->('foreign');
    my ( $ook, $oerr ) = $call->('own');
    ok( $uconfig->web_settings->{no_editor} == 0 && $fok && $ook,
        'unguarded premise: valid editable config, flagless foreign reuse and explicit live transition both return plainly' )
      or diag "foreign=$ferr own=$oerr";
    _wfile( $ufile, "{\"web\":{\n", 0644 );
    my $settings = eval { $uconfig->web_settings };
    my $serr = $@ // '';
    ok( !$settings && $serr =~ /\S/,
        'unguarded premise: the malformed operator config really throws in web_settings' )
      or diag "settings=" . ( $settings ? 'hash' : 'undef' ) . " error=$serr";
    ( $fok, $ferr ) = $call->('foreign');
    ok( !$fok && $ferr =~ /\S/,
        'unreadable policy refuses another project listener loudly, never reads as editable success' )
      or diag 'returned=' . ( $fok // 'undef' ) . " error=$ferr";
    ( $ook, $oerr ) = $call->('own');
    ok( !$ook && $oerr =~ /\S/,
        'unreadable policy refuses the explicit live transition loudly, before any marker can publish' )
      or diag 'returned=' . ( $ook // 'undef' ) . " error=$oerr";
    _wfile( $ufile, "{}\n", 0644 );
    ( $fok, $ferr ) = $call->('foreign');
    ( $ook, $oerr ) = $call->('own');
    ok( $fok && $ook,
        'repair guard: the identical calls return plainly again once the config is valid' )
      or diag "foreign=$ferr own=$oerr";
    chdir $home or die "chdir $home: $!";
}

# CodeRabbit 6415493734, major 1, verified on the real
# JSON path before pinning: Developer::Dashboard::JSON
# (JSON::XS, utf8, canonical, pretty) decodes 0.0,
# 1e-400 and 0e0 as NOK zero and re-encodes each as the
# integer 0, and -0.0 as -0, which decodes back IOK.
# The read side rightly fails every float closed, but
# every whole-file writer through _load_writable_global
# loads the operator file, changes its own key and
# re-encodes the lot, so an unrelated save silently
# turns the unreadable marker into an explicit --editor
# nobody wrote. -0 is IOK at read, a plain 0 already;
# 2, 0.5, "", "0", null, booleans and containers all
# re-encode to a shape the read still closes, and 1e400
# re-encodes as inf, which no read accepts, so the float
# zeroes are the only opening class. Judged: every
# writable-global road a caller can reach without an
# installed skill (the skill alias fallback rides the
# same loader), the three spellings, another root's
# entry under an unrelated save and under an explicit
# save on both the same-file and the distinct operator
# file roads - the distinct road loads the operator file
# directly, so a loader-only fix misses it. Contract,
# not mechanism: still read-only afterwards, whether the
# save preserves the closed entry or refuses loudly with
# the bytes standing. A blanket refusal of every
# unreadable entry is not open to the fix: the guard
# above already pins a corrupt string entry preserved
# through a successful save. Own-root explicit repair is
# unjudged. Valid markers stay ordinary.
{
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    require JSON::PP;
    my $json  = JSON::PP->new->canonical;
    my $bytes = sub {
        my ($file) = @_;
        open my $fh, '<:raw', $file or die "read $file: $!";
        local $/;
        my $content = <$fh>;
        close $fh;
        return $content // '';
    };
    my $make = sub {
        my ( $fresh, $name, %opts ) = @_;
        my $repo = File::Spec->catdir( $fresh, $name );
        make_path( File::Spec->catdir( $repo, '.git' ) );
        if ( $opts{layer} ) {
            _wfile( File::Spec->catfile( $repo, '.developer-dashboard',
                    'config', 'config.json' ),
                qq|{"web":{"host":"127.0.0.1","port":17890,"no_editor":false}}\n|, 0644 );
        }
        _wfile( File::Spec->catfile( $repo, '.developer-dashboard.json' ),
            qq|{"web":{"no_editor":false}}\n|, 0644 );
        my $cpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
        my $ccfg   = Developer::Dashboard::Config->new(
            files => Developer::Dashboard::FileRegistry->new( paths => $cpaths ),
            paths => $cpaths, repo_root => $repo );
        return { repo => $repo, paths => $cpaths, cfg => $ccfg };
    };
    my $stage = sub {
        my $fresh = tempdir( CLEANUP => 1 );
        $ENV{HOME} = $fresh;
        my $a    = $make->( $fresh, 'repo-a' );
        my $file = File::Spec->catfile(
            $a->{paths}->home_runtime_path, 'config', 'config.json' );
        return ( $fresh, $a, $file );
    };
    # Save a real --no-editor for one root, then spell its
    # value as the float token in the standing bytes.
    my $float_marker = sub {
        my ( $who, $file, $token ) = @_;
        chdir $who->{repo} or die "chdir $who->{repo}: $!";
        $who->{cfg}->save_global_web_settings( no_editor => 1 );
        my $cfg  = $json->decode( $bytes->($file) );
        my @keys = keys %{ $cfg->{web}{no_editor_explicit} };
        die 'premise lost: marker map is not one entry' if @keys != 1;
        $cfg->{web}{no_editor_explicit}{ $keys[0] } = { no_editor => 'RAWTOKEN' };
        my $text = $json->encode($cfg);
        $text =~ s/"RAWTOKEN"/$token/ or die 'premise lost: token not placed';
        _wfile( $file, $text . "\n", 0644 );
        return $text . "\n";
    };
    my $read = sub {
        my ($who) = @_;
        chdir $who->{repo} or die "chdir $who->{repo}: $!";
        my $settings = eval { $who->{cfg}->web_settings };
        return $settings ? $settings->{no_editor} : 'died';
    };
    # CodeRabbit 6417667026, test minor: success alone is
    # not the contract - a save that quietly does nothing
    # would pass a still-closed cell. A successful save
    # must have applied the very update, alias or explicit
    # choice it was asked for; a refused one keeps the
    # standing bytes and says why.
    my $decoded = sub {
        my $cfg = eval { $json->decode( $bytes->( $_[0] ) ) };
        return ref($cfg) eq 'HASH' ? $cfg : {};
    };
    my $judge = sub {
        my ( $name, $saved, $error, $file, $standing, $who, $applied ) = @_;
        my $after = $read->($who);
        my $landed = $saved ? ( eval { $applied->() ? 1 : 0 } || 0 ) : 0;
        ok( ( $after eq 'died' || $after == 1 )
              && ( $landed
                || ( !$saved && $error =~ /\S/ && $bytes->($file) eq $standing ) ),
            "$name: still read-only afterwards, the requested update applied or refused loudly with bytes standing" )
          or diag 'saved=' . ( $saved // 'undef' ) . " applied=$landed error=$error"
          . " no_editor=$after operator=" . $bytes->($file);
    };
    my $repo_true = sub {
        _wfile( File::Spec->catfile( $_[0]{repo}, '.developer-dashboard.json' ),
            qq|{"web":{"no_editor":true}}\n|, 0644 );
    };

    for my $case (
        [ 'bind', sub { $_[0]->save_global_web_settings( host => '0.0.0.0', port => 17891 ) },
            sub { my $w = $decoded->( $_[0] )->{web} || {};
                  ( $w->{host} // '' ) eq '0.0.0.0' && ( $w->{port} // 0 ) == 17891 } ],
        [ 'workers', sub { $_[0]->save_global_web_workers(3) },
            sub { ( $decoded->( $_[0] )->{web}{workers} // 0 ) == 3 } ],
        [ 'defaults', sub { $_[0]->save_global_defaults( { web => { port => 17891 } } ) },
            sub { ( $decoded->( $_[0] )->{web}{port} // 0 ) == 17891 } ],
        [ 'path alias', sub { $_[0]->save_global_path_alias( 'probe', $_[1] ) },
            sub { ( $decoded->( $_[0] )->{path_aliases}{probe} // '' ) =~ /repo-a\z/ } ],
        [ 'file alias', sub { $_[0]->save_global_file_alias( 'probe', $_[1] ) },
            sub { ( $decoded->( $_[0] )->{file_aliases}{probe} // '' ) =~ /repo-a\z/ } ],
        # The alias stands before the float does, so a
        # successful removal is observable at all.
        [ 'alias removal', sub { $_[0]->remove_global_path_alias('probe') },
            sub { my $al = $decoded->( $_[0] )->{path_aliases};
                  !( ref($al) eq 'HASH' && exists $al->{probe} ) },
            sub { $_[0]->save_global_path_alias( 'probe', $_[1] ) } ],
      )
    {
        my ( $name, $save, $applied, $prep ) = @{$case};
        my ( $fresh, $a, $file ) = $stage->();
        if ($prep) {
            chdir $a->{repo} or die "chdir $a->{repo}: $!";
            $prep->( $a->{cfg}, $a->{repo} );
        }
        my $standing = $float_marker->( $a, $file, '0.0' );
        my $before   = $read->($a);
        ok( ( $before eq 'died' || $before == 1 )
              && ( !$prep || exists $decoded->($file)->{path_aliases}{probe} ),
            "float $name premise: a 0.0 marker fails closed over repo false" )
          or diag "no_editor=$before operator=$standing";
        my $saved = eval { $save->( $a->{cfg}, $a->{repo} ); 1 };
        $judge->( "an unrelated $name save over a 0.0 marker never mints an --editor",
            $saved, $@ // '', $file, $standing, $a, sub { $applied->($file) } );
    }
    for my $token ( '1e-400', '-0.0' ) {
        my ( $fresh, $a, $file ) = $stage->();
        my $standing = $float_marker->( $a, $file, $token );
        my $before   = $read->($a);
        my $saved    = eval { $a->{cfg}->save_global_web_workers(3); 1 };
        my $error    = $@ // '';
        ok( $before eq 'died' || $before == 1,
            "float $token premise: the marker fails closed over repo false" )
          or diag "no_editor=$before";
        $judge->( "a workers save over a $token marker never mints an --editor",
            $saved, $error, $file, $standing, $a,
            sub { ( $decoded->($file)->{web}{workers} // 0 ) == 3 } );
    }

    # Another root's float: the caller never reads B's
    # entry, so a current-root-only check still opens B.
    # The explicit half stands A over a repo true, so a
    # successful --editor is a policy that visibly changed
    # (read-only to editable), never the repo false A would
    # have answered anyway.
    for my $case (
        [ 'an unrelated workers save from A', 0,
            sub { $_[0]->save_global_web_workers(3) },
            sub { ( $decoded->( $_[0] )->{web}{workers} // 0 ) == 3 } ],
        [ 'A explicit --editor on the same file', 1,
            sub { $_[0]->save_global_web_settings( no_editor => 0 ) },
            sub { my $own = $read->( $_[1] ); $own ne 'died' && $own == 0 } ],
      )
    {
        my ( $name, $a_true, $save, $applied ) = @{$case};
        my ( $fresh, $a, $file ) = $stage->();
        $repo_true->($a) if $a_true;
        my $b        = $make->( $fresh, 'repo-b' );
        my $standing = $float_marker->( $b, $file, '0.0' );
        my $before   = $read->($b);
        my $a_before = $read->($a);
        chdir $a->{repo} or die "chdir $a->{repo}: $!";
        my $saved = eval { $save->( $a->{cfg} ); 1 };
        my $error = $@ // '';
        ok( ( $before eq 'died' || $before == 1 )
              && ( !$a_true || ( $a_before ne 'died' && $a_before == 1 ) ),
            "other-root float premise ($name): B closed over repo false"
              . ( $a_true ? ', A read-only by its repo true' : '' ) )
          or diag "B=$before A=$a_before";
        $judge->( "$name never opens B", $saved, $error, $file, $standing, $b,
            sub { $applied->( $file, $a ) } );
    }
    {
        # Distinct files: A carries a project layer, so its
        # explicit save loads the home operator file
        # directly, outside the writable loader.
        my ( $fresh, $a, $file ) = $stage->();
        my $layered = $make->( $fresh, 'repo-layered', layer => 1 );
        $repo_true->($layered);
        my $b       = $make->( $fresh, 'repo-b' );
        my $standing = $float_marker->( $b, $file, '1e-400' );
        my $before   = $read->($b);
        my $a_before = $read->($layered);
        chdir $layered->{repo} or die "chdir $layered->{repo}: $!";
        my $saved = eval {
            $layered->{cfg}->save_global_web_settings(
                no_editor => 0, host => '0.0.0.0', port => 17891 );
            1;
        };
        my $error = $@ // '';
        ok( ( $before eq 'died' || $before == 1 )
              && $a_before ne 'died' && $a_before == 1,
            'distinct operator float premise: B closed, A layered and read-only by its repo true' )
          or diag "B=$before A=$a_before";
        $judge->( 'a layered A explicit --editor never opens B through the operator re-encode',
            $saved, $error, $file, $standing, $b, sub {
                chdir $layered->{repo} or die "chdir $layered->{repo}: $!";
                my $own = eval { $layered->{cfg}->web_settings } or return 0;
                return $own->{no_editor} == 0
                  && $own->{host} eq '0.0.0.0' && $own->{port} == 17891;
            } );
    }
    for my $valid ( 1, 0 ) {
        my ( $fresh, $a, $file ) = $stage->();
        chdir $a->{repo} or die "chdir $a->{repo}: $!";
        $a->{cfg}->save_global_web_settings( no_editor => $valid );
        my $saved = eval { $a->{cfg}->save_global_web_workers(3); 1 };
        my $error = $@ // '';
        my $after = $a->{cfg}->web_settings;
        ok( $saved && $after->{no_editor} == $valid && $after->{workers} == 3,
            "valid marker guard (no_editor=$valid): a workers save is ordinary and the choice stands" )
          or diag "error=$error no_editor=$after->{no_editor} workers=$after->{workers}";
    }

    # The duplicate body major, same read: -f alone decides
    # absence, so an operator config.json that stands as a
    # directory or a dangling symlink is skipped exactly as
    # an absent file and repo false answers editable. A
    # standing unreadable operator path may be the saved
    # --no-editor nobody repaired: closed, never skipped.
    # A FIFO rides the same -f branch and stands below in
    # one bounded child: a fix that opens before it stats
    # would hang that child, never the suite.
    {
        my ( $fresh, $a, $file ) = $stage->();
        my $absent = $read->($a);
        make_path($file);
        my $dir = $read->($a);
        ok( $absent ne 'died' && $absent == 0,
            'absent operator guard: no file at all is no choice, repo false stands' )
          or diag "no_editor=$absent";
        ok( $dir eq 'died' || $dir == 1,
            'an operator config.json standing as a directory fails closed, never skipped as absent' )
          or diag "no_editor=$dir file=$file";
    }
    {
        my ( $fresh, $a, $file ) = $stage->();
        _wfile( $file, "{}\n", 0644 );
        my $other = File::Spec->catfile( $fresh, '.d2', 'config', 'config.json' );
        $other = File::Spec->catfile( $fresh, '.developer-dashboard', 'config', 'config.json' )
          if $other eq $file;
        make_path($other);
        my $dir = $read->($a);
        ok( $dir eq 'died' || $dir == 1,
            'the other home name standing as a directory fails closed too, as its garbled file does' )
          or diag "no_editor=$dir other=$other";
    }
  SKIP: {
        my ( $fresh, $a, $file ) = $stage->();
        make_path( ( File::Spec->splitpath($file) )[1] );
        skip 'symlinks unavailable', 1
          if !eval { symlink File::Spec->catfile( $fresh, 'gone.json' ), $file; 1 }
          || !-l $file;
        my $dangling = $read->($a);
        ok( $dangling eq 'died' || $dangling == 1,
            'a dangling symlink operator config.json fails closed, never skipped as absent' )
          or diag "no_editor=$dangling file=$file";
    }

    # CodeRabbit 6417667026, Config major 1: the lstat that
    # now separates standing from absent treats every
    # failure as absence. Only ENOENT is absence; a lookup
    # that cannot even reach the operator path (EACCES on a
    # parent, ENOTDIR under a regular file) may be hiding
    # the saved --no-editor, so it fails closed exactly as
    # the standing unreadable paths above do. Staged as
    # ENOTDIR - a regular file where the config directory
    # belongs - because this suite may run as root, where a
    # permission staging proves nothing. Verified live at
    # c7ad57d5: web_settings does not die earlier on this
    # staging (the layered -f reads simply skip it), it
    # answers repo false, editable. No skip for the errno
    # spelling: a platform whose lstat spells this lookup
    # ENOENT (Windows path-not-found) is exactly where a
    # fix keyed on the errno alone leaves the operator
    # config hidden behind a regular file reading absent,
    # so the premise is the staging itself - a regular
    # file where the config directory belongs, lstat
    # failing whatever it is called - and that host judges
    # the defect instead of skipping it. The product can
    # always tell: the parent stands and is no directory.
    # Closed or a loud die both satisfy the contract, as
    # above; the genuinely absent guard stands in the
    # directory cell.
    {
        my ( $fresh, $a, $file ) = $stage->();
        my $config_dir = ( File::Spec->splitpath($file) )[1];
        $config_dir =~ s{[\\/]\z}{};
        _wfile( $config_dir, "a file where the config directory belongs\n", 0644 );
        my @lstat   = lstat $file;
        my $errno   = 0 + $!;
        my $message = "$!";
        my $blocked = $read->($a);
        ok( -f $config_dir && !@lstat && $errno,
            'blocked lookup premise: a regular file stands where the config directory belongs and lstat of the operator config fails' )
          or diag "lstat=@lstat errno=$errno $message file=$file";
        ok( $blocked eq 'died' || $blocked == 1,
            'an operator config behind a blocked lookup fails closed, never absent, whatever the errno spelling' )
          or diag "no_editor=$blocked errno=$errno $message file=$file";

        # The other home name is the same operator: a valid
        # empty primary does not excuse a blocked alias.
        my ( $fresh2, $a2, $file2 ) = $stage->();
        _wfile( $file2, "{}\n", 0644 );
        my $other = File::Spec->catfile( $fresh2, '.d2', 'config', 'config.json' );
        $other = File::Spec->catfile( $fresh2, '.developer-dashboard', 'config', 'config.json' )
          if $other eq $file2;
        my $other_dir = ( File::Spec->splitpath($other) )[1];
        $other_dir =~ s{[\\/]\z}{};
        _wfile( $other_dir, "a file where the config directory belongs\n", 0644 );
        my @other_lstat = lstat $other;
        my $other_errno = 0 + $!;
        my $alias       = $read->($a2);
        ok( !@other_lstat && $other_errno
              && ( $alias eq 'died' || $alias == 1 ),
            'the other home name behind a blocked lookup fails closed too' )
          or diag "no_editor=$alias errno=$other_errno other=$other";
    }

    # CodeRabbit 6417667026, Config major 2: the read above
    # fails a dangling symlink config.json closed, but every
    # writer still decides absence with -f or -e, so the
    # writable loader starts empty, the explicit operator
    # check never loads it, and the initializer seeds over
    # it - one unrelated save renames a fresh editable file
    # over the link and repo false stands. Verified live at
    # c7ad57d5 for every road below: closed before, save
    # succeeds, link gone, editable after. Contract: a
    # standing non-regular config is refused loudly, the
    # link stands pointing where it pointed, and the policy
    # stays closed - a silent no-op success would lie about
    # an update that never landed, the initializer included,
    # which cannot ensure a writable file it must not
    # replace. A FIFO rides the same branch, staged below
    # under a bound; a directory is
    # never rewritten (the rename dies, the initializer
    # sees it standing). Genuinely absent stays ordinary.
  SKIP: {
        my $probe_dir = tempdir( CLEANUP => 1 );
        skip 'symlinks unavailable', 20
          if !eval { symlink File::Spec->catfile( $probe_dir, 'gone.json' ),
              File::Spec->catfile( $probe_dir, 'probe.json' ); 1 }
          || !-l File::Spec->catfile( $probe_dir, 'probe.json' );
        my $dangle = sub {
            my ( $fresh, $file ) = @_;
            make_path( ( File::Spec->splitpath($file) )[1] );
            my $target = File::Spec->catfile( $fresh, 'gone.json' );
            symlink $target, $file or die "symlink $file: $!";
            return $target;
        };
        my $standing_link = sub {
            my ( $file, $target ) = @_;
            return -l $file && ( readlink($file) // '' ) eq $target;
        };
        for my $case (
            [ 'workers',       sub { $_[0]->save_global_web_workers(3) } ],
            [ 'bind',          sub { $_[0]->save_global_web_settings( host => '0.0.0.0', port => 17891 ) } ],
            [ 'defaults',      sub { $_[0]->save_global_defaults( { web => { port => 17891 } } ) } ],
            [ 'path alias',    sub { $_[0]->save_global_path_alias( 'probe', $_[1] ) } ],
            [ 'file alias',    sub { $_[0]->save_global_file_alias( 'probe', $_[1] ) } ],
            [ 'alias removal', sub { $_[0]->remove_global_path_alias('probe') } ],
            [ 'explicit --editor on the same file',
                sub { $_[0]->save_global_web_settings( no_editor => 0 ) } ],
            [ 'initializer',   sub { $_[0]->ensure_global_file } ],
          )
        {
            my ( $name, $save ) = @{$case};
            my ( $fresh, $a, $file ) = $stage->();
            my $target = $dangle->( $fresh, $file );
            my $before = $read->($a);
            chdir $a->{repo} or die "chdir $a->{repo}: $!";
            my $saved = eval { $save->( $a->{cfg}, $a->{repo} ); 1 };
            my $error = $@ // '';
            my $after = $read->($a);
            ok( ( $before eq 'died' || $before == 1 ),
                "dangling $name premise: the link fails closed over repo false" )
              or diag "no_editor=$before file=$file";
            ok( !$saved && $error =~ /\S/ && $standing_link->( $file, $target )
                  && ( $after eq 'died' || $after == 1 ),
                "$name over a dangling symlink config refuses loudly, link standing, still read-only" )
              or diag 'saved=' . ( $saved // 'undef' ) . " error=$error"
              . " no_editor=$after link=" . ( -l $file ? 1 : 0 )
              . " regular=" . ( -f $file ? 1 : 0 ) . " file=$file";
        }

        # Distinct files: a layered caller loads the home
        # operator file outside the writable loader, so a
        # loader-only fix misses the explicit check. The
        # refusal is prepared before anything is written, so
        # the layered bind stands byte for byte too. Both
        # directions: --editor would open this root, and
        # --no-editor replacing the link would open every
        # other root the link was closing.
        for my $case ( [ '--editor', 0 ], [ '--no-editor', 1 ] ) {
            my ( $name, $choice ) = @{$case};
            my ( $fresh, $a, $file ) = $stage->();
            my $layered = $make->( $fresh, 'repo-layered', layer => 1 );
            my $b       = $make->( $fresh, 'repo-b' );
            my $target  = $dangle->( $fresh, $file );
            my $layer_file = File::Spec->catfile( $layered->{repo},
                '.developer-dashboard', 'config', 'config.json' );
            my $layer_before = $bytes->($layer_file);
            my $before       = $read->($layered);
            my $b_before     = $read->($b);
            chdir $layered->{repo} or die "chdir $layered->{repo}: $!";
            my $saved = eval {
                $layered->{cfg}->save_global_web_settings(
                    no_editor => $choice, host => '0.0.0.0', port => 17891 );
                1;
            };
            my $error = $@ // '';
            my $after = $read->($layered);
            my $b_after = $read->($b);
            ok( ( $before eq 'died' || $before == 1 )
                  && ( $b_before eq 'died' || $b_before == 1 ),
                "distinct dangling $name premise: layered A and B both closed over repo false" )
              or diag "A=$before B=$b_before";
            ok( !$saved && $error =~ /\S/ && $standing_link->( $file, $target )
                  && $bytes->($layer_file) eq $layer_before
                  && ( $after eq 'died' || $after == 1 )
                  && ( $b_after eq 'died' || $b_after == 1 ),
                "a layered explicit $name over a dangling operator link refuses loudly, link and layered bytes standing, nobody opened" )
              or diag 'saved=' . ( $saved // 'undef' ) . " error=$error"
              . " A=$after B=$b_after link=" . ( -l $file ? 1 : 0 )
              . ' layered=' . $bytes->($layer_file);
        }
    }
    # A FIFO where the operator config stands, the shape
    # the dangling cells above name and never stage. One
    # bounded child does every read and write, because a
    # regression here hangs on open rather than failing,
    # and the parent only stats: no done flag inside the
    # bound is a kill and a red, never a hung suite.
  SKIP: {
        skip 'FIFOs are not a POSIX shape here', 3
          if $^O eq 'MSWin32' || !eval { require POSIX; POSIX->can('mkfifo') };
        my ( $fresh, $a, $file ) = $stage->();
        make_path( ( File::Spec->splitpath($file) )[1] );
        my $made = eval { POSIX::mkfifo( $file, 0644 ) };
        skip 'mkfifo refused here', 3 if !$made || !-p $file;
        ok( -p $file, 'fifo premise: a named pipe stands where the operator config belongs' );
        my $outcomes = File::Spec->catfile( $fresh, 'fifo-outcomes' );
        my $script   = File::Spec->catfile( $fresh, 'fifo.pl' );
        _wfile( $script, <<'CHILD', 0644 );
use strict; use warnings;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;
my ( $fresh, $repo, $outcomes ) = @ARGV;
chdir $repo or die $!;
my $paths = Developer::Dashboard::PathRegistry->new( home => $fresh );
my $config = Developer::Dashboard::Config->new(
    files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    paths => $paths, repo_root => $repo );
my @lines;
my $settings = eval { $config->web_settings };
push @lines, 'read=' . ( $settings ? ( $settings->{no_editor} // 'undef' ) : 'died' );
for my $case (
    [ 'workers', sub { $config->save_global_web_workers(3) } ],
    [ 'editor',  sub { $config->save_global_web_settings( no_editor => 0 ) } ],
    [ 'init',    sub { $config->ensure_global_file } ],
  )
{
    my ( $name, $save ) = @{$case};
    my $saved = eval { $save->(); 1 };
    my $error = $@ // '';
    push @lines, "$name=" . ( $saved ? 'saved' : $error =~ /\S/ ? 'died' : 'silent' );
}
open my $fh, '>', $outcomes or die $!;
print {$fh} "$_\n" for @lines;
close $fh;
CHILD
        my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
        my $pid  = Developer::Dashboard::GoRoutine::spawn(
            [ $^X,
            '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
            '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
            '-I' . File::Spec->catdir( $repo, 'lib' ),
            $script, $fresh, $a->{repo}, $outcomes ], {} );
        my $deadline = Time::HiRes::time() + 15;
        select( undef, undef, undef, 0.05 )
          while !-e $outcomes && Time::HiRes::time() < $deadline;
        if ( !-e $outcomes ) {
            eval { Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' ) };
        }
        eval { _bounded_wait($pid) };
        my $text = _bytes($outcomes) // '';
        my %got = $text =~ /^(\w+)=(\S+)$/mg;
        ok( ( $got{read} // '' ) eq 'died' || ( $got{read} // '' ) eq '1',
            'a FIFO operator config fails closed on read, inside the bound, never a hang' )
          or diag "outcomes=$text";
        ok( ( grep { ( $got{$_} // '' ) eq 'died' } qw(workers editor init) ) == 3
              && -p $file,
            'every writer over a FIFO config refuses loudly and the pipe stands' )
          or diag "outcomes=$text pipe=" . ( -p $file ? 1 : 0 );
    }
    {
        my ( $fresh, $a, $file ) = $stage->();
        my $absent = !lstat $file;
        chdir $a->{repo} or die "chdir $a->{repo}: $!";
        my $saved = eval { $a->{cfg}->save_global_web_workers(3); 1 };
        my $error = $@ // '';
        my $after = eval { $a->{cfg}->web_settings } || {};
        ok( $absent && $saved && ( $after->{workers} // 0 ) == 3
              && ( $after->{no_editor} // 1 ) == 0,
            'genuinely absent guard: a workers save creates the config and applies, repo false stands' )
          or diag "error=$error workers=" . ( $after->{workers} // 'undef' )
          . ' no_editor=' . ( $after->{no_editor} // 'undef' );
    }
    {
        my ( $fresh, $a, $file ) = $stage->();
        my $absent = !lstat $file;
        chdir $a->{repo} or die "chdir $a->{repo}: $!";
        my $saved = eval { $a->{cfg}->ensure_global_file; 1 };
        my $error = $@ // '';
        ok( $absent && $saved && -f $file && !-l $file,
            'genuinely absent guard: the initializer still seeds a regular config.json' )
          or diag "error=$error file=$file";
    }
    $ENV{HOME} = $home;
    chdir $home or die "chdir $home: $!";
}

# CodeRabbit 6415493734, major 2, scrutinised to its
# reachable shape. The claim as spelled cannot happen:
# a caller under DEVELOPER_DASHBOARD_CONFIGS elsewhere
# records a different config_root and the preflight
# refuses, and a listener only the process table finds
# carries no scope at all and an explicit choice refuses
# it unconfirmed. The real shape is narrower and true.
# State is keyed by runtime root, never by the config
# environment, so one project shares one web state
# whatever the environment says. A project-layer
# listener started with no environment records
# config_root as the layer config directory but reads
# its editor policy from home alone; a caller pointing
# DEVELOPER_DASHBOARD_CONFIGS (or the overlay) at that
# very directory matches config_root and project_root
# exactly, saves its --no-editor into the layer file the
# listener never reads for policy, and is handed the
# standing pid as success while the socket stays
# editable. The reverse stands too, and flaglessly a
# caller already read-only under the other source is
# handed the editable listener, the own-project twin of
# the foreign flagless ruling above. What is missing
# from the recorded scope is the operator-policy source
# itself. Schema-free, as the project cells above: the
# product writes the state through its own start_web at
# the established seams, whichever identity a fix
# records, and the caller is the real CLI. An editable
# flagless caller under the other source is unjudged:
# refusing every source mismatch and refusing only an
# explicit or read-only one both pass. Same-source
# explicit reuse stays ordinary in both directions.
{
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $set_env = sub {
        my ( $s, $kind ) = @_;
        $ENV{HOME} = $s->{fresh};
        delete $ENV{DEVELOPER_DASHBOARD_CONFIGS};
        delete $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
        $ENV{DEVELOPER_DASHBOARD_CONFIGS}       = $s->{projcfg} if $kind eq 'configs';
        $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY} = $s->{projcfg} if $kind eq 'overlay';
    };
    my $fresh_config = sub {
        my ($s) = @_;
        my $paths = Developer::Dashboard::PathRegistry->new( home => $s->{fresh} );
        return Developer::Dashboard::Config->new(
            files => Developer::Dashboard::FileRegistry->new( paths => $paths ),
            paths => $paths, repo_root => $s->{proj} );
    };
    my $view = sub {
        my ( $s, $kind ) = @_;
        $set_env->( $s, $kind );
        chdir $s->{proj} or die "chdir $s->{proj}: $!";
        return $fresh_config->($s)->web_settings->{no_editor};
    };
    my $stage = sub {
        my ($listener) = @_;
        my $sock = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
        ) or die "listen: $!";
        my $fresh = tempdir( CLEANUP => 1 );
        my $proj  = File::Spec->catdir( $fresh, 'proj' );
        make_path( File::Spec->catdir( $proj, '.git' ) );
        _wfile( File::Spec->catfile( $proj, '.developer-dashboard',
                'config', 'config.json' ),
            qq|{"collectors":[{"name":"housekeeper","disable":1}],|
              . qq|"web":{"no_editor":false}}\n|, 0644 );
        my $s = { fresh => $fresh, proj => $proj, sock => $sock,
            port => $sock->sockport, listener => $listener };
        $ENV{HOME} = $fresh;
        delete $ENV{DEVELOPER_DASHBOARD_CONFIGS};
        delete $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
        chdir $proj or die "chdir $proj: $!";
        my $fpaths = Developer::Dashboard::PathRegistry->new( home => $fresh );
        $s->{projcfg} = $fpaths->config_root;
        $set_env->( $s, $listener );
        my $ffiles  = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
        my $fconfig = Developer::Dashboard::Config->new(
            files => $ffiles, paths => $fpaths, repo_root => $proj );
        my $fmanager = Developer::Dashboard::RuntimeManager->new(
            app_builder => sub { die "app_builder must not be reached\n" },
            config => $fconfig, files => $ffiles, paths => $fpaths,
            runner => Developer::Dashboard::CollectorRunner->new(
                collectors => Developer::Dashboard::Collector->new( paths => $fpaths ),
                config => $fconfig, files => $ffiles, paths => $fpaths ),
        );
        $s->{manager} = $fmanager;
        {
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::_ps_processes =
              sub { return () };
            local *Developer::Dashboard::RuntimeManager::_windows_background_web_command =
              sub { return ('perl.exe') };
            local *Developer::Dashboard::RuntimeManager::_background_web_command =
              sub { return ('perl') };
            local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
              sub { return $$ };
            local *Developer::Dashboard::GoRoutine::spawn = sub { return $$ };
            local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
              sub { return ($$) };
            local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
              sub { return { $$ => ['127.0.0.1'] } };
            local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
              sub { return 1 };
            local *Developer::Dashboard::RuntimeManager::_configured_websocket_port =
              sub { return undef };
            local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
              sub { return 1 };
            $s->{started} = eval {
                $fmanager->start_web( host => '127.0.0.1', port => $s->{port},
                    workers => 1, ssl => 0 );
            };
            $s->{start_error} = $@ // '';
        }
        $s->{seen} = $fmanager->running_web;
        return $s;
    };
    my $serve = sub {
        my ( $s, $kind, @flags ) = @_;
        $set_env->( $s, $kind );
        chdir $s->{proj} or die "chdir $s->{proj}: $!";
        return _bounded_capture {
            system( $^X,
                '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
                '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
                '-I' . File::Spec->catdir( $repo, 'lib' ),
                File::Spec->catfile( $repo, 'bin', 'd2' ),
                'serve', @flags,
                '--workers', 1, '--port', $s->{port}, '--host', '127.0.0.1' );
        };
    };
    my $premise = sub {
        my ( $s, $name, $caller ) = @_;
        ok( defined $s->{started} && $s->{started} == $$
              && $s->{seen} && $s->{seen}->{pid} == $$
              && defined $s->{seen}->{config_root}
              && $s->{seen}->{config_root} eq $s->{projcfg}
              && $view->( $s, $s->{listener} ) == 0
              && $view->( $s, $caller ) == 0,
            "$name premise: product-written layer listener, config root is the layer, editable under both sources" )
          or diag 'started=' . ( $s->{started} // 'undef' )
          . " error=$s->{start_error} projcfg=$s->{projcfg}"
          . ' recorded=' . ( $s->{seen} ? ( $s->{seen}->{config_root} // 'undef' ) : 'no listener' );
    };
    my $refused = sub {
        my ( $name, $out, $err, $exit ) = @_;
        ok( $exit != 0
              && "$out$err" =~ /already running|still running|live|stop it|policy|operator|scope|unconfirmed/i
              && $out !~ /"pid"\s*:/,
            "$name dies loudly, no success JSON" )
          or diag "exit=$exit out=$out err=$err";
    };

    {
        my $s = $stage->('home');
        $premise->( $s, 'configs-at-the-layer', 'configs' );
        my ( $out, $err, $exit ) = $serve->( $s, 'configs', '--no-editor' );
        $refused->( 'explicit --no-editor under CONFIGS pointed at the recorded layer, policy read from home',
            $out, $err, $exit );
        ok( $view->( $s, 'configs' ) == 0 && $view->( $s, 'home' ) == 0,
            'refused other-source --no-editor: nothing committed under either source' )
          or diag 'configs=' . $view->( $s, 'configs' ) . ' home=' . $view->( $s, 'home' );
        ( $out, $err, $exit ) = $serve->( $s, 'home', '--no-editor' );
        ok( $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/ && $view->( $s, 'home' ) == 1,
            'guard: the listener own policy source still takes explicit --no-editor and it lands' )
          or diag "exit=$exit out=$out err=$err";
        close $s->{sock};
    }
    {
        my $s = $stage->('configs');
        $premise->( $s, 'layer listener, home caller', 'home' );
        my ( $out, $err, $exit ) = $serve->( $s, 'home', '--no-editor' );
        $refused->( 'explicit --no-editor from home over a listener whose policy is the layer file',
            $out, $err, $exit );
        ok( $view->( $s, 'home' ) == 0 && $view->( $s, 'configs' ) == 0,
            'refused reverse other-source --no-editor: nothing committed under either source' )
          or diag 'home=' . $view->( $s, 'home' ) . ' configs=' . $view->( $s, 'configs' );
        ( $out, $err, $exit ) = $serve->( $s, 'configs', '--no-editor' );
        ok( $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/ && $view->( $s, 'configs' ) == 1,
            'guard: the layer policy source still takes explicit --no-editor and it lands' )
          or diag "exit=$exit out=$out err=$err";
        close $s->{sock};
    }
    {
        my $s = $stage->('home');
        $premise->( $s, 'overlay-at-the-layer', 'overlay' );
        my ( $out, $err, $exit ) = $serve->( $s, 'overlay', '--no-editor' );
        $refused->( 'explicit --no-editor under an overlay pointed at the recorded layer',
            $out, $err, $exit );
        ok( $view->( $s, 'overlay' ) == 0 && $view->( $s, 'home' ) == 0,
            'refused overlay --no-editor: nothing committed under either source' )
          or diag 'overlay=' . $view->( $s, 'overlay' ) . ' home=' . $view->( $s, 'home' );
        close $s->{sock};
    }
    {
        my $s = $stage->('home');
        $set_env->( $s, 'configs' );
        chdir $s->{proj} or die "chdir $s->{proj}: $!";
        $fresh_config->($s)->save_global_web_settings( no_editor => 1 );
        ok( defined $s->{started} && $s->{started} == $$
              && $view->( $s, 'configs' ) == 1 && $view->( $s, 'home' ) == 0,
            'flagless other-source premise: caller read-only under the layer file, the listener reads home and stays editable' )
          or diag 'configs=' . $view->( $s, 'configs' ) . ' home=' . $view->( $s, 'home' );
        my ( $out, $err, $exit ) = $serve->( $s, 'configs' );
        $refused->( 'a flagless read-only serve under the other policy source is never handed the editable listener',
            $out, $err, $exit );
        close $s->{sock};
    }
    delete $ENV{DEVELOPER_DASHBOARD_CONFIGS};
    delete $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    $ENV{HOME} = $home;
    chdir $home or die "chdir $home: $!";
}


# Legacy state without editor_policy_files (Ryan's
# ruling, 18 Dec 2026: legacy refuses reuse, named).
# The policy-source round above records where a listener
# reads its editor marker, but deliberately left a
# listener predating the record ordinary. In substance
# that listener is unconfirmed, exactly as a listener
# recording no project was: project and config root can
# match this caller exactly while the standing socket
# reads its policy from home and the caller, under
# CONFIGS or an overlay at the recorded layer, saves an
# explicit choice into a file it never reads - or a
# flagless caller already read-only under its own source
# is handed the editable socket as success. Nobody
# proved which file the legacy listener reads, so an
# explicit choice and a flagless read-only caller refuse
# it by name, committing nothing; stop it first, and the
# fresh start writes a modern record. An editable
# flagless caller asks for no choice and still reuses
# plainly, as with every other unconfirmed shape above,
# and same-source modern reuse is guarded in the block
# above, so the fix may not refuse every listener.
# Absence is not the only legacy spelling the current
# condition skips: an empty list and a non-list record
# name no policy file either, so both are judged, or a
# fix keyed on the key merely existing leaves them open.
# The caller's mode comes from its full web settings:
# read-only by a saved choice over repo false, and by
# repo value alone with no marker. Explicit --editor
# from an editable caller is judged too, so a fix that
# refuses only read-only callers still reds. Real CLI,
# socket held by this process, housekeeper disabled,
# state through the product's own writer naming this
# project and config root and no policy source. This
# block is deliberately current-schema, and says so: a
# legacy record is by definition a state in today's
# schema with today's policy key absent, empty or
# malformed, which no current product run can stage, so
# the key and the scope fields stand named here and the
# fixture moves with any schema rename. A fresh
# fixture per case, so no red-state success can commit a
# choice into the next cell's premise.
{
    my $sock = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
    ) or die "listen: $!";
    my $port = $sock->sockport;
    my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $serve = sub {
        my (%case) = @_;
        my $fresh   = tempdir( CLEANUP => 1 );
        my $configs = File::Spec->catdir( $fresh, 'configs' );
        my $proj    = File::Spec->catdir( $fresh, 'proj' );
        make_path( $configs, File::Spec->catdir( $proj, '.git' ) );
        _wfile( File::Spec->catfile( $configs, 'config.json' ),
            qq|{"collectors":[{"name":"housekeeper","disable":1}]}\n|, 0644 );
        _wfile( File::Spec->catfile( $proj, '.developer-dashboard.json' ),
            $case{repo_true}
            ? qq|{"web":{"no_editor":true}}\n|
            : qq|{"web":{"no_editor":false}}\n|, 0644 );
        local $ENV{HOME} = $fresh;
        local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $configs;
        delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
        my $fpaths  = Developer::Dashboard::PathRegistry->new( home => $fresh );
        my $ffiles  = Developer::Dashboard::FileRegistry->new( paths => $fpaths );
        my $mkconfig = sub {
            return Developer::Dashboard::Config->new(
                files => $ffiles, paths => $fpaths, repo_root => $proj );
        };
        chdir $proj or die "chdir $proj: $!";
        $mkconfig->()->save_global_web_settings( no_editor => 1 )
          if $case{saved};
        my $before  = $mkconfig->()->web_settings->{no_editor};
        my $fconfig = $mkconfig->();
        my $fmanager = Developer::Dashboard::RuntimeManager->new(
            app_builder => sub { die "app_builder must not be reached\n" },
            config => $fconfig, files => $ffiles, paths => $fpaths,
            runner => Developer::Dashboard::CollectorRunner->new(
                collectors => Developer::Dashboard::Collector->new( paths => $fpaths ),
                config => $fconfig, files => $ffiles, paths => $fpaths ),
        );
        my %state = ( host => '127.0.0.1', port => $port, workers => 1,
            ssl => 0, status => 'running', pid => $$,
            _identity_fields( $fmanager, $$ ),
            config_root  => $fpaths->config_root,
            project_root => $fmanager->_project_identity );
        $state{editor_policy_files} = $case{record} if exists $case{record};
        $fmanager->_write_web_state( \%state );
        $ffiles->write( 'web_pid', "$$\n" );
        my $seen = $fmanager->running_web;
        my ( $out, $err, $exit ) = _bounded_capture {
            system( $^X,
                '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
                '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
                '-I' . File::Spec->catdir( $repo, 'lib' ),
                File::Spec->catfile( $repo, 'bin', 'd2' ),
                'serve', @{ $case{flags} || [] },
                '--workers', 1, '--port', $port, '--host', '127.0.0.1' );
        };
        my $after    = $mkconfig->()->web_settings->{no_editor};
        my $standing = $fmanager->running_web;
        my $cfgbytes = '';
        if ( open my $fh, '<:raw', File::Spec->catfile( $configs, 'config.json' ) ) {
            local $/; $cfgbytes = <$fh> // ''; close $fh;
        }
        chdir $home or die "chdir $home: $!";
        return ( $seen, $before, $out, $err, $exit, $after, $standing, $cfgbytes );
    };
    my $named = sub {
        my ( $name, $out, $err, $exit ) = @_;
        ok( $exit != 0
              && "$out$err" =~ /already running/i
              && "$out$err" =~ /policy|legacy|unconfirmed|predates/i
              && $out !~ /"pid"\s*:/,
            "$name refuses the legacy listener by name, no success JSON" )
          or diag "exit=$exit out=$out err=$err";
    };

    my ( $seen, $before, $out, $err, $exit, $after, $standing, $cfgbytes ) =
      $serve->( flags => ['--no-editor'] );
    ok( $seen && $seen->{pid} == $$ && defined $seen->{project_root}
          && defined $seen->{config_root}
          && !exists $seen->{editor_policy_files} && $before == 0,
        'legacy premise: own project and config root confirmed, no policy source recorded, caller editable' );
    $named->( 'explicit --no-editor', $out, $err, $exit );
    ok( $after == 0 && $cfgbytes !~ /no_editor_explicit/
          && $standing && $standing->{pid} == $$
          && !exists $standing->{editor_policy_files},
        'refused legacy --no-editor: nothing committed, listener untouched and never branded with this caller policy source' )
      or diag "after=$after config=$cfgbytes";

    ( undef, $before, $out, $err, $exit, $after, $standing, $cfgbytes ) =
      $serve->( flags => ['--editor'] );
    $named->( 'explicit --editor from an editable caller', $out, $err, $exit );
    ok( $before == 0 && $after == 0 && $cfgbytes !~ /no_editor_explicit/,
        'refused legacy --editor: no explicit choice was committed either' )
      or diag "before=$before after=$after config=$cfgbytes";

    ( undef, $before, $out, $err, $exit, $after, $standing ) =
      $serve->( saved => 1 );
    ok( $before == 1,
        'legacy no-flag premise: caller read-only by saved choice over repo false' );
    $named->( 'a flagless read-only serve', $out, $err, $exit );
    ok( $after == 1 && $standing && $standing->{pid} == $$
          && !exists $standing->{editor_policy_files},
        'refused flagless legacy serve: saved choice stands, listener untouched and unbranded' );

    ( $seen, $before, $out, $err, $exit, $after ) =
      $serve->( repo_true => 1, record => [] );
    ok( $seen && ref( $seen->{editor_policy_files} ) eq 'ARRAY'
          && !@{ $seen->{editor_policy_files} } && $before == 1,
        'empty record premise: a policy list naming no file, caller read-only by repo alone' );
    $named->( 'a flagless repo read-only serve over an empty policy record',
        $out, $err, $exit );

    ( $seen, $before, $out, $err, $exit, $after, $standing, $cfgbytes ) =
      $serve->( flags => ['--no-editor'], record => 'home' );
    ok( $seen && ( $seen->{editor_policy_files} // '' ) eq 'home',
        'malformed record premise: the policy record is no list of files at all' );
    $named->( 'explicit --no-editor over a malformed policy record',
        $out, $err, $exit );
    ok( $after == 0 && $cfgbytes !~ /no_editor_explicit/,
        'refused malformed-record --no-editor: nothing committed' )
      or diag "after=$after config=$cfgbytes";

    ( undef, $before, $out, $err, $exit, $after ) = $serve->();
    ok( $before == 0 && $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/ && $after == 0,
        'guard: an editable flagless caller still reuses the legacy listener plainly' )
      or diag "exit=$exit out=$out err=$err after=$after";
    close $sock;
}

# CodeRabbit 6417667026, the runtime majors. Four shapes
# the policy-source record still lets through. Schema,
# stated plainly per shape rather than claimed away: (B)
# and (C) are product-written end to end and name no
# state field but the pid; (D) starts from a
# product-written state with only the pid rewritten and
# compares it opaquely; (A) alone is deliberately
# current-schema, because a legacy record and a record
# naming another policy file are states no current
# product run stages, so its scope fields stand named
# and the fixture moves with any schema rename.
# (A) The CLI preflight is not the only door: start_web
# returns a satisfying listener before it ever refuses, so
# a direct caller whose own policy is read-only is handed
# a legacy listener, or one reading another policy file,
# at the very endpoint it asked for. (B) Policy identity
# by device and inode calls two homes one operator when
# their config files are hardlinked, but the explicit
# choice is saved by atomic replace, which breaks the
# link: the marker lands in the caller's home alone and
# the listener, reading its own, never sees it. (C) One
# directory named by DEVELOPER_DASHBOARD_CONFIGS and by
# the overlay records the same config root and the same
# policy file, yet the two callers do not read the same
# policy: the replacement never sees home, the overlay
# stands over it, so a plain read-only home value makes
# the overlay caller read-only beside an editable
# replacement listener. (D) Adoption rewrites the pid and
# keeps the scope, so a positively foreign listener found
# during readiness is persisted wearing the spawned
# the spawned serve's scope; and scopeless adoption,
# the fix that landed, still reads ready on the foreign
# answers and names the foreign pid in both records.
# Guards throughout: editable legacy reuse, own-source
# reuse in every spelling, and the spawned listener
# itself ready with its state intact, so no fix may refuse
# or strip everything.
{
    my $repo    = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
    my $ctx_for = sub {
        my ( $h, $proj ) = @_;
        my $p = Developer::Dashboard::PathRegistry->new( home => $h );
        my $f = Developer::Dashboard::FileRegistry->new( paths => $p );
        my $c = Developer::Dashboard::Config->new(
            files => $f, paths => $p, repo_root => $proj );
        my $m = Developer::Dashboard::RuntimeManager->new(
            app_builder => sub { die "app_builder must not be reached\n" },
            config => $c, files => $f, paths => $p,
            runner => Developer::Dashboard::CollectorRunner->new(
                collectors => Developer::Dashboard::Collector->new( paths => $p ),
                config => $c, files => $f, paths => $p ),
        );
        return { paths => $p, files => $f, config => $c, manager => $m };
    };
    my $stage_start = sub {
        my ( $ctx, $port ) = @_;
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_ps_processes =
          sub { return () };
        local *Developer::Dashboard::RuntimeManager::_windows_background_web_command =
          sub { return ('perl.exe') };
        local *Developer::Dashboard::RuntimeManager::_background_web_command =
          sub { return ('perl') };
        local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
          sub { return $$ };
        local *Developer::Dashboard::GoRoutine::spawn = sub { return $$ };
        local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
          sub { return ($$) };
        local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
          sub { return { $$ => ['127.0.0.1'] } };
        local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
          sub { return 1 };
        local *Developer::Dashboard::RuntimeManager::_configured_websocket_port =
          sub { return undef };
        local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
          sub { return 1 };
        my $started = eval {
            $ctx->{manager}->start_web( host => '127.0.0.1', port => $port,
                workers => 1, ssl => 0 );
        };
        return ( $started, $@ // '' );
    };
    my $cli_serve = sub {
        my ( $proj, $port, @flags ) = @_;
        chdir $proj or die "chdir $proj: $!";
        return _bounded_capture {
            system( $^X,
                '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
                '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
                '-I' . File::Spec->catdir( $repo, 'lib' ),
                File::Spec->catfile( $repo, 'bin', 'd2' ),
                'serve', @flags,
                '--workers', 1, '--port', $port, '--host', '127.0.0.1' );
        };
    };
    my $refused_cli = sub {
        my ( $name, $out, $err, $exit ) = @_;
        ok( $exit != 0
              && "$out$err" =~ /already running|still running|live|stop it|policy|operator|scope|unconfirmed/i
              && $out !~ /"pid"\s*:/,
            "$name dies loudly, no success JSON" )
          or diag "exit=$exit out=$out err=$err";
    };
    my $no_env = sub {
        delete $ENV{DEVELOPER_DASHBOARD_CONFIGS};
        delete $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
    };

    # (A) start_web itself, deliberately current-schema as
    # stated above, the legacy fixture above cloned:
    # own project and config root standing at the requested
    # endpoint, the caller direct, never the CLI preflight.
    # Both platform start paths die if reached, so a return
    # or a refusal is the whole judgement and nothing spawns.
    {
        my $sock = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
        ) or die "listen: $!";
        my $port   = $sock->sockport;
        my $direct = sub {
            my (%case)  = @_;
            my $fresh   = tempdir( CLEANUP => 1 );
            my $configs = File::Spec->catdir( $fresh, 'configs' );
            my $proj    = File::Spec->catdir( $fresh, 'proj' );
            make_path( $configs, File::Spec->catdir( $proj, '.git' ) );
            _wfile( File::Spec->catfile( $configs, 'config.json' ),
                qq|{"collectors":[{"name":"housekeeper","disable":1}]}\n|, 0644 );
            _wfile( File::Spec->catfile( $proj, '.developer-dashboard.json' ),
                qq|{"web":{"no_editor":false}}\n|, 0644 );
            local $ENV{HOME} = $fresh;
            local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $configs;
            delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
            chdir $proj or die "chdir $proj: $!";
            my $ctx = $ctx_for->( $fresh, $proj );
            $ctx->{config}->save_global_web_settings( no_editor => 1 )
              if $case{saved};
            my $before = $ctx_for->( $fresh, $proj )->{config}
              ->web_settings->{no_editor};
            my %state = ( host => '127.0.0.1', port => $port, workers => 1,
                ssl => 0, status => 'running', pid => $$,
                _identity_fields( $ctx->{manager}, $$ ),
                config_root  => $ctx->{paths}->config_root,
                project_root => $ctx->{manager}->_project_identity );
            $state{editor_policy_files} =
                [ File::Spec->catfile( $fresh, 'elsewhere', 'config.json' ) ]
              if ( $case{record} // '' ) eq 'different';
            $state{editor_policy_files} = $ctx->{manager}->_editor_policy_files
              if ( $case{record} // '' ) eq 'own';
            if ( exists $case{record_value} ) {
                my $value = $case{record_value};
                $value = $value->( $ctx->{manager}->_editor_policy_files )
                  if ref($value) eq 'CODE';
                $state{editor_policy_files} = $value;
            }
            $ctx->{manager}->_write_web_state( \%state );
            $ctx->{files}->write( 'web_pid', "$$\n" );
            my $seen    = $ctx->{manager}->running_web;
            my $spawned = 0;
            my ( $got, $error );
            {
                no warnings 'redefine';
                local *Developer::Dashboard::RuntimeManager::_start_web_background =
                  sub { $spawned++; die "spawn reached\n" };
                local *Developer::Dashboard::RuntimeManager::_start_web_windows_background =
                  sub { $spawned++; die "spawn reached\n" };
                $got = eval {
                    $ctx->{manager}->start_web( host => '127.0.0.1',
                        port => $port, workers => 1, ssl => 0 );
                };
                $error = $@ // '';
            }
            chdir $home or die "chdir $home: $!";
            return { seen => $seen, before => $before, got => $got,
                error => $error, spawned => $spawned };
        };

        my $r = $direct->( saved => 1 );
        ok( $r->{seen} && $r->{seen}->{pid} == $$
              && defined $r->{seen}->{project_root}
              && defined $r->{seen}->{config_root}
              && !exists $r->{seen}->{editor_policy_files} && $r->{before} == 1,
            'direct legacy premise: own scope at the requested endpoint, no policy source, caller read-only by saved choice' );
        ok( !defined $r->{got} && $r->{error} =~ /already running/i
              && $r->{error} =~ /policy|legacy|unconfirmed/i && !$r->{spawned},
            'direct start_web: a read-only caller is never returned the legacy listener it satisfies' )
          or diag 'got=' . ( $r->{got} // 'undef' ) . " error=$r->{error} spawned=$r->{spawned}";

        $r = $direct->( saved => 1, record => 'different' );
        ok( $r->{seen} && $r->{seen}->{pid} == $$
              && ref( $r->{seen}->{editor_policy_files} ) eq 'ARRAY'
              && @{ $r->{seen}->{editor_policy_files} } == 1 && $r->{before} == 1,
            'direct different-policy premise: a modern record naming another policy file, caller read-only' );
        ok( !defined $r->{got} && $r->{error} =~ /already running/i
              && $r->{error} =~ /policy|operator|scope|unconfirmed/i && !$r->{spawned},
            'direct start_web: a read-only caller is never returned a listener reading another policy file' )
          or diag 'got=' . ( $r->{got} // 'undef' ) . " error=$r->{error} spawned=$r->{spawned}";

        $r = $direct->();
        ok( $r->{before} == 0 && defined $r->{got} && $r->{got} == $$ && !$r->{spawned},
            'guard: direct start_web still returns the legacy listener to an editable caller, nothing spawned' )
          or diag 'got=' . ( $r->{got} // 'undef' ) . " error=$r->{error} spawned=$r->{spawned}";
        $r = $direct->( saved => 1, record => 'own' );
        ok( $r->{before} == 1 && defined $r->{got} && $r->{got} == $$ && !$r->{spawned},
            'guard: direct start_web still returns the own-policy listener to its read-only caller, nothing spawned' )
          or diag 'got=' . ( $r->{got} // 'undef' ) . " error=$r->{error} spawned=$r->{spawned}";
        # Malformed policy records, direct: every shape
        # that is not a list of file names is unconfirmed
        # in exactly the legacy way, a sound name carrying
        # an empty one beside it included.
        for my $cell (
            [ 'an empty list', [] ],
            [ 'a bare word', 'home' ],
            [ 'an empty name', [''] ],
            [ 'an undef name', [undef] ],
            [ 'an object name', [ {} ] ],
            [ 'the own file beside an empty name', sub { [ @{ $_[0] }, '' ] } ],
            [ 'a numeric name', [123] ],
          )
        {
            my ( $name, $value ) = @{$cell};
            $r = $direct->( saved => 1, record_value => $value );
            ok( !defined $r->{got} && $r->{error} =~ /already running/i
                  && $r->{error} =~ /policy|legacy|unconfirmed/i && !$r->{spawned},
                "direct start_web: a record naming $name is never returned to a read-only caller" )
              or diag 'got=' . ( $r->{got} // 'undef' ) . " error=$r->{error} spawned=$r->{spawned}";
        }
        # The volume is part of the file. _same_policy_file
        # discards it, so on Windows the own policy path
        # under an absent drive letter reads as the own
        # file today. UNC spellings ride the same fix and
        # stand unjudged: statting an absent share can hang
        # for minutes, and a pin may not buy that. For the
        # fix list: Config 1490, 134, 141 and 1452 rebuild
        # paths with catpath and must carry the volume too.
      SKIP: {
            my ($absent) = grep { !-d "$_:\\" } 'D' .. 'Z';
            skip 'the volume shape stands on Windows alone', 1
              if $^O ne 'MSWin32' || !$absent;
            $r = $direct->( saved => 1, record_value => sub {
                my ($own) = @_;
                return [ map { my $f = $_; $f =~ s/\A[A-Za-z]:/$absent:/; $f } @{$own} ];
            } );
            ok( !defined $r->{got} && $r->{error} =~ /already running/i
                  && $r->{error} =~ /policy|operator|scope|unconfirmed/i && !$r->{spawned},
                'direct start_web: the own policy path under an absent volume is another file, refused' )
              or diag 'got=' . ( $r->{got} // 'undef' ) . " error=$r->{error} spawned=$r->{spawned}";
        }
        # The schema guard the current-schema fixture above
        # leans on: a product-written state really carries
        # the three scope fields, the policy list spelled
        # independently here, so a rename reds this cell by
        # name instead of quietly hollowing the fixture.
        {
            my $fresh   = tempdir( CLEANUP => 1 );
            my $configs = File::Spec->catdir( $fresh, 'configs' );
            my $proj    = File::Spec->catdir( $fresh, 'proj' );
            make_path( $configs, File::Spec->catdir( $proj, '.git' ) );
            _wfile( File::Spec->catfile( $configs, 'config.json' ),
                qq|{"collectors":[{"name":"housekeeper","disable":1}]}\n|, 0644 );
            local $ENV{HOME} = $fresh;
            local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $configs;
            delete local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
            chdir $proj or die "chdir $proj: $!";
            my $ctx = $ctx_for->( $fresh, $proj );
            my ( $started, $error ) = $stage_start->( $ctx, $port );
            my $state = $ctx->{manager}->web_state || {};
            chdir $home or die "chdir $home: $!";
            my @proj_stat  = stat $proj;
            my @root_stat  = defined $state->{project_root} ? stat $state->{project_root} : ();
            my @conf_stat  = stat $configs;
            my @croot_stat = defined $state->{config_root} ? stat $state->{config_root} : ();
            ok( defined $started
                  && exists $state->{config_root}
                  && exists $state->{project_root}
                  && exists $state->{editor_policy_files}
                  && ref( $state->{editor_policy_files} ) eq 'ARRAY'
                  && @{ $state->{editor_policy_files} } == 1
                  && $state->{editor_policy_files}[0]
                    eq File::Spec->catfile( $configs, 'config.json' )
                  && @conf_stat && @croot_stat
                  && $conf_stat[0] == $croot_stat[0] && $conf_stat[1] == $croot_stat[1]
                  && @proj_stat && @root_stat
                  && $proj_stat[0] == $root_stat[0] && $proj_stat[1] == $root_stat[1],
                'schema guard: a product-written state carries config root, project root and the one policy file, spelled independently' )
              or diag 'started=' . ( $started // 'undef' ) . " error=$error state="
              . join( ',', map { "$_=" . ( ref $state->{$_} ? join( '|', @{ $state->{$_} } ) : $state->{$_} // 'undef' ) }
                  qw(config_root project_root editor_policy_files) );
        }
        close $sock;
    }

    # (B) Two homes, one shared project layer, both policy
    # pairs hardlinked. The listener is product-staged under
    # the first home with no environment; the caller is the
    # real CLI under the second. Skipped whole where the
    # filesystem will not hardlink or the inodes do not read
    # back one file, because then the shape cannot stand.
    {
        my $sock = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
        ) or die "listen: $!";
        my $port = $sock->sockport;
        my $top  = tempdir( CLEANUP => 1 );
        my $h1   = File::Spec->catdir( $top, 'h1' );
        my $h2   = File::Spec->catdir( $top, 'h2' );
        my $proj = File::Spec->catdir( $top, 'proj' );
        make_path( File::Spec->catdir( $proj, '.git' ) );
        _wfile( File::Spec->catfile( $proj, '.developer-dashboard',
                'config', 'config.json' ),
            qq|{"collectors":[{"name":"housekeeper","disable":1}],|
              . qq|"web":{"no_editor":false}}\n|, 0644 );
        my $linked = 1;
        for my $name ( '.developer-dashboard', '.d2' ) {
            my $one = File::Spec->catfile( $h1, $name, 'config', 'config.json' );
            my $two = File::Spec->catfile( $h2, $name, 'config', 'config.json' );
            _wfile( $one, "{}\n", 0644 );
            make_path( File::Spec->catdir( $h2, $name, 'config' ) );
            $linked = 0 if !link( $one, $two );
            my @a = stat $one;
            my @b = stat $two;
            $linked = 0
              if !( @a && @b && $a[1] && $b[1] && $a[1] == $b[1] );
        }
        my $view = sub {
            my ($h) = @_;
            $ENV{HOME} = $h;
            $no_env->();
            chdir $proj or die "chdir $proj: $!";
            return $ctx_for->( $h, $proj )->{config}->web_settings->{no_editor};
        };
      SKIP: {
            skip 'policy files cannot be hardlinked into one inode here', 4
              if !$linked;
            $ENV{HOME} = $h1;
            $no_env->();
            chdir $proj or die "chdir $proj: $!";
            my $ctx = $ctx_for->( $h1, $proj );
            my ( $started, $error ) = $stage_start->( $ctx, $port );
            my $seen = $ctx->{manager}->running_web;
            ok( defined $started && $started == $$ && $seen && $seen->{pid} == $$
                  && $view->($h1) == 0 && $view->($h2) == 0,
                'hardlinked premise: product-written listener under the first home, both policy pairs one inode, editable under both homes' )
              or diag 'started=' . ( $started // 'undef' ) . " error=$error";
            $ENV{HOME} = $h2;
            $no_env->();
            my ( $out, $err, $exit ) = $cli_serve->( $proj, $port, '--no-editor' );
            $refused_cli->(
                'explicit --no-editor from the hardlinked second home, whose atomic save the listener never reads',
                $out, $err, $exit );
            ok( $view->($h1) == 0 && $view->($h2) == 0,
                'refused hardlinked --no-editor: nothing committed under either home' )
              or diag 'h1=' . $view->($h1) . ' h2=' . $view->($h2);
            $ENV{HOME} = $h1;
            $no_env->();
            ( $out, $err, $exit ) = $cli_serve->( $proj, $port, '--no-editor' );
            ok( $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/ && $view->($h1) == 1,
                'guard: the listener own home still takes explicit --no-editor and it lands' )
              or diag "exit=$exit out=$out err=$err";
        }
        close $sock;
    }

    # (C) One directory, two spellings of the environment.
    # The project carries .git alone - no layer, no repo web
    # value - the named directory disables the housekeeper
    # and says nothing about the editor, and home carries a
    # plain read-only value with no marker. Replacement
    # reads editable, overlay reads home and stands
    # read-only, and the record today cannot tell them
    # apart. Same-spelling reuse is guarded in both forms.
    {
        my $stage = sub {
            my ($kind) = @_;
            my $sock = IO::Socket::INET->new(
                LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
            ) or die "listen: $!";
            my $fresh = tempdir( CLEANUP => 1 );
            my $proj  = File::Spec->catdir( $fresh, 'proj' );
            my $c     = File::Spec->catdir( $fresh, 'c' );
            make_path( File::Spec->catdir( $proj, '.git' ) );
            _wfile( File::Spec->catfile( $c, 'config.json' ),
                qq|{"collectors":[{"name":"housekeeper","disable":1}]}\n|, 0644 );
            _wfile( File::Spec->catfile( $fresh, '.developer-dashboard',
                    'config', 'config.json' ),
                qq|{"web":{"no_editor":true}}\n|, 0644 );
            my $s = { fresh => $fresh, proj => $proj, c => $c,
                sock => $sock, port => $sock->sockport };
            $s->{set} = sub {
                my ($k) = @_;
                $ENV{HOME} = $fresh;
                $no_env->();
                $ENV{DEVELOPER_DASHBOARD_CONFIGS}        = $c if $k eq 'configs';
                $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY} = $c if $k eq 'overlay';
                chdir $proj or die "chdir $proj: $!";
            };
            $s->{view} = sub {
                $s->{set}->( $_[0] );
                return $ctx_for->( $fresh, $proj )->{config}
                  ->web_settings->{no_editor};
            };
            $s->{set}->($kind);
            my $ctx = $ctx_for->( $fresh, $proj );
            ( $s->{started}, $s->{error} ) = $stage_start->( $ctx, $s->{port} );
            $s->{seen} = $ctx->{manager}->running_web;
            return $s;
        };

        my $s = $stage->('configs');
        ok( defined $s->{started} && $s->{started} == $$
              && $s->{seen} && $s->{seen}->{pid} == $$
              && $s->{view}->('configs') == 0 && $s->{view}->('overlay') == 1,
            'configs-versus-overlay premise: replacement listener editable, the same directory as overlay reads plain read-only home' )
          or diag 'started=' . ( $s->{started} // 'undef' ) . " error=$s->{error}"
          . ' configs=' . $s->{view}->('configs') . ' overlay=' . $s->{view}->('overlay');
        $s->{set}->('overlay');
        my ( $out, $err, $exit ) = $cli_serve->( $s->{proj}, $s->{port} );
        $refused_cli->(
            'a flagless read-only overlay serve over the editable replacement listener at the same directory',
            $out, $err, $exit );
        $s->{set}->('configs');
        ( $out, $err, $exit ) = $cli_serve->( $s->{proj}, $s->{port} );
        ok( $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/,
            'guard: the same replacement spelling still reuses its listener plainly' )
          or diag "exit=$exit out=$out err=$err";
        close $s->{sock};

        $s = $stage->('overlay');
        ok( defined $s->{started} && $s->{started} == $$
              && $s->{seen} && $s->{seen}->{pid} == $$
              && $s->{view}->('overlay') == 1,
            'overlay listener premise: product-written under the overlay, read-only by plain home' )
          or diag 'started=' . ( $s->{started} // 'undef' ) . " error=$s->{error}";
        $s->{set}->('overlay');
        ( $out, $err, $exit ) = $cli_serve->( $s->{proj}, $s->{port} );
        ok( $exit == 0 && $out =~ /"pid"\s*:\s*$$\b/ && $s->{view}->('overlay') == 1,
            'guard: the same overlay spelling still reuses its read-only listener plainly' )
          or diag "exit=$exit out=$out err=$err";
        close $s->{sock};
    }

    # (D) A positively foreign sole listener is not this
    # serve at all. Adopting it scopeless is the cheapest
    # lie and it is the one standing today: readiness
    # reads ready on the foreign answers and the state
    # and web_pid both name the foreign pid, so the start
    # reports a serve it never spawned, at an endpoint
    # somebody else holds. Ryan's ruling, 18 Dec 2026, as
    # given to this seat: contention refuses loudly, no wait.
    # It does not yet stand in ticket 546, and cleanup
    # ownership, the family root and the exact wording are
    # unruled; the cells below pin the safe defaults and say
    # so, and tester text is not a ruling. Not-ready is not
    # that contract - readiness would burn its whole
    # stability budget (300 polls in production) and the
    # restart caller would clean up and retry a port
    # somebody else holds, saying only that the serve
    # could not be confirmed. The start paths already
    # refuse a contending foreign listener by name, even
    # beside the spawned serve (the contention block
    # above), so readiness may not be weaker: any
    # positively foreign contending listener - sole, or
    # beside the own child in either order, wildcard or
    # unreadable address - dies at the first observation
    # naming the processes holding the port, with no poll
    # sleep taken and neither record naming the foreign
    # pid. The die stands outside the restart caller's
    # eval, so it cannot be retried into a wait either.
    # What becomes of the standing state beyond that is
    # not prescribed. A foreign listener on another
    # specific address never contends and must not kill
    # the serve, exactly as at start.
    # The state is product-written by the staged start
    # above with only the pid rewritten to the spawned
    # sleeper, and the guard compares it opaquely, so no
    # scope field name stands here. Foreign is the test's
    # own knowledge, never the product judgement under
    # test: both sleepers are spawned by this test, and
    # the test reads the parentage itself - procfs, ps, or
    # CIM on Windows - skipping only where it cannot read
    # it at all. Both readiness branches are judged where
    # procfs stands, because the forced Windows branch
    # still finds its process table there; elsewhere only
    # the native branch, since a forced branch on macOS or
    # Windows would look for a table source that host does
    # not have and red on the staging, not the product.
    {
        my $sock = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1, ReuseAddr => 1,
        ) or die "listen: $!";
        my $port  = $sock->sockport;
        my $fresh = tempdir( CLEANUP => 1 );
        my $proj  = File::Spec->catdir( $fresh, 'proj' );
        make_path( File::Spec->catdir( $proj, '.git' ) );
        $ENV{HOME} = $fresh;
        $no_env->();
        chdir $proj or die "chdir $proj: $!";
        my $ctx = $ctx_for->( $fresh, $proj );
        my ( $started, $start_error ) = $stage_start->( $ctx, $port );
        my %state = %{ $ctx->{manager}->web_state || {} };
        # The spawned serve spawns its own listener, as a
        # real wrapper does: p starts r through GoRoutine
        # inside itself, never a fork this test arranges,
        # and names it in a file. Without the descendant a
        # fix could refuse every pid but the spawned one
        # and break every real start while passing here.
        # A FRESH family stands for every cell, because
        # cleanup ownership on the refusal is unruled (Ryan
        # judgement owed): both start paths terminate the
        # spawned child before the identical die, and a
        # readiness fix copying that must pass exactly as a
        # non-cleaning die does. No cell here judges whether
        # p or r survives a refusal, and no later cell ever
        # reuses a pid an earlier refusal may have killed.
        # The kid file is renamed into place and waited on
        # as a parseable pid, never existence alone, and
        # every spawned pid is registered so a death in
        # this block leaks no sleeper.
        my $parent_script = File::Spec->catfile( $fresh, 'parent.pl' );
        _wfile( $parent_script, <<'CHILD', 0644 );
use strict; use warnings;
use Developer::Dashboard::GoRoutine ();
my ($kidfile) = @ARGV;
my $kid = Developer::Dashboard::GoRoutine::spawn(
    [ $^X, '-e', 'while (1) { sleep 1 }' ], {} );
open my $fh, '>', $kidfile . '.tmp' or die $!;
print {$fh} "$kid\n";
close $fh;
rename $kidfile . '.tmp', $kidfile or die $!;
while (1) { sleep 1 }
CHILD
        my @spawned_all;
        my $family_no = 0;
        my $spawn_family = sub {
            $family_no++;
            my $kidfile = File::Spec->catfile( $fresh, "kid-$family_no" );
            my $p = Developer::Dashboard::GoRoutine::spawn(
                [ $^X,
                '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
                '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
                '-I' . File::Spec->catdir( $repo, 'lib' ),
                $parent_script, $kidfile ], {} );
            push @spawned_all, $p if $p;
            my $r;
            my $deadline = Time::HiRes::time() + 15;
            while ( !$r && Time::HiRes::time() < $deadline ) {
                ($r) = ( _bytes($kidfile) // '' ) =~ /\A(\d+)\s*\z/;
                select( undef, undef, undef, 0.05 ) if !$r;
            }
            push @spawned_all, $r if $r;
            return ( $p, $r );
        };
        my $reap_family = sub {
            my (@pids) = grep { $_ } @_;
            eval { Developer::Dashboard::GoRoutine::terminate_process( $_, 'KILL' ) }
              for @pids;
            eval { _bounded_wait($_) } for @pids;
            return;
        };
        END { $reap_family->(@spawned_all) if $reap_family }
        my ( $p, $r ) = $spawn_family->();
        my $q = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'while (1) { sleep 1 }' ], {} );
        push @spawned_all, $q if $q;
        ok( defined $started && %state && $p && $q && $r
              && $p != $q && $r != $p && $r != $q,
            'adoption staging: a product-written state, the spawned serve, its own child and a foreign sibling' )
          or diag 'started=' . ( $started // 'undef' ) . " error=$start_error p="
          . ( $p // 'none' ) . ' q=' . ( $q // 'none' ) . ' r=' . ( $r // 'none' );
        my %parent_cache;
        my $parent_of = sub {
            my ($pid) = @_;
            return $parent_cache{$pid} if exists $parent_cache{$pid};
            my $parent;
            if ( open my $fh, '<', "/proc/$pid/stat" ) {
                my $stat = do { local $/; <$fh> };
                close $fh;
                my $close = defined $stat ? rindex( $stat, ')' ) : -1;
                $parent = ( split ' ', substr( $stat, $close + 2 ) )[1]
                  if $close >= 0;
            }
            elsif ( $^O eq 'MSWin32' ) {
                my ($out) = _bounded_capture {
                    system 'powershell', '-NoProfile', '-Command',
                      "(Get-CimInstance Win32_Process -Filter 'ProcessId=$pid').ParentProcessId";
                };
                ($parent) = ( $out // '' ) =~ /(\d+)/;
            }
            else {
                my ($out) = _bounded_capture { system 'ps', '-o', 'ppid=', '-p', $pid };
                ($parent) = ( $out // '' ) =~ /(\d+)/;
            }
            $parent = undef if defined $parent && $parent !~ /\A\d+\z/;
            return $parent_cache{$pid} = $parent;
        };
        my $chain_excludes = sub {
            my ( $pid, $other ) = @_;
            my $cur = $pid;
            for ( 1 .. 64 ) {
                return 0 if $cur == $other;
                $cur = $parent_of->($cur);
                return 1 if !defined $cur || $cur <= 1;
            }
            return 1;
        };
        my $readable = $p && $q && $r
          && defined $parent_of->($p) && defined $parent_of->($q)
          && defined $parent_of->($r);
        my @branches = -r '/proc/self/stat'
          ? ( [ 'posix', 0 ], [ 'windows', 1 ] )
          : $^O eq 'MSWin32' ? ( [ 'windows', 1 ] ) : ( [ 'posix', 0 ] );
      SKIP: {
            # Per branch: five refusals, the caller, the own
            # listener, two descendant cells and the ancestor.
            skip 'this test cannot read process parentage on this host',
              1 + 10 * @branches
              if !$readable;
            ok( $chain_excludes->( $q, $p ) && $chain_excludes->( $p, $q )
                  && !$chain_excludes->( $r, $p ) && $chain_excludes->( $r, $q ),
                'adoption premise: by the test own parentage read, the child stands under the spawned serve and the foreign sleeper under neither' )
              or diag "p=$p parent=" . ( $parent_of->($p) // 'none' )
              . " q=$q parent=" . ( $parent_of->($q) // 'none' ) . " test=$$";
            $reap_family->( $r, $p );
            require Data::Dumper;
            my $opaque = sub {
                return Data::Dumper->new( [ $_[0] ] )->Sortkeys(1)->Terse(1)->Dump;
            };
            my ( @listeners, $addrs, $windows, $seen_listeners, $cleaning );
            local $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS}    = 3;
            local $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS} = 2;
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::is_windows =
              sub { return $windows };
            local *Developer::Dashboard::RuntimeManager::_ps_processes =
              sub { return () };
            local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
              sub { $seen_listeners = 1; return @listeners };
            local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
              sub { return $addrs };
            # Accepting, never silent: the sole enumerated
            # listener necessarily accepts, so a stub that
            # says otherwise masks the very road a foreign
            # port answers on.
            local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
              sub { return 1 };
            # Cleanup recorded at the established seam both
            # start paths use, and called through, so a
            # cleaning refusal really cleans; the flag keeps
            # its waits out of the decision count below.
            my $real_terminate =
              \&Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child;
            my @cleaned;
            local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
              sub {
                my ( $self, $pid ) = @_;
                push @cleaned, $pid;
                my $was_cleaning = $cleaning;
                $cleaning = 1;
                my $got = eval { $real_terminate->( $self, $pid ) };
                my $error = $@;
                $cleaning = $was_cleaning;
                die $error if $error;
                return $got;
              };
            # No wait means no DECISION poll, judged as a
            # fact and not a clock: a poll-interval read
            # before the listeners are first seen is a
            # deadline read, and one inside the cleanup seam
            # is teardown, so neither counts. A refusal that
            # sees the foreign listener and then polls,
            # confirms or burns the stability budget counts
            # here however fast the stub makes it.
            my $waits = 0;
            local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval =
              sub { $waits++ if $seen_listeners && !$cleaning; return 0.01 };
            my $stage_state = sub {
                my ($pid) = @_;
                # Issue 479: the pid rewritten is the spawned
                # serve's, so its own token stands beside it;
                # the staging process's token under another
                # pid is a record that positively disagrees
                # with the holder, and no gate may prove it.
                my %staged = ( %state, pid => $pid );
                delete @staged{qw(startticks starttime)};
                %staged = ( %staged,
                    _identity_fields( $ctx->{manager}, $pid ) );
                $ctx->{manager}->_write_web_state( \%staged );
                $ctx->{files}->write( 'web_pid', "$pid\n" );
                $seen_listeners = 0;
                $waits          = 0;
                @cleaned        = ();
                return;
            };
            for my $branch (@branches) {
                my ($name) = @{$branch};
                $windows = $branch->[1];
                # Ryan ruling, 19 Dec 2026, proof 1337
                # macOS 926/927: own-child descent stands
                # nowhere in 546, and macOS has no identity
                # listing by 479 design, so descent proof
                # cannot exist there. No skip and no ps
                # listing in 546: where no listing exists
                # the descendant cells assert the safe
                # outcome by name, where one exists they
                # stay hard exactly as before. The
                # not-ready arm burns the whole stability
                # budget - three polls at the stubbed
                # interval here, 300 polls at 0.1 seconds
                # plus each poll's work in production -
                # which is the availability price of a
                # wrapper shape production does not
                # produce, never a safety waiver. macOS
                # descent is 620/619 ground.
                my $has_listing =
                  defined eval { $ctx->{manager}->_identity_rows };
                # Every contending shape the start paths
                # refuse, at readiness: sole, beside the own
                # child in either enumeration order, wildcard,
                # and an address that could not be read. The
                # last two are decided inside the standing
                # contending contract already, so they stand
                # as regression guards, not new roads. Loud is
                # a die naming this foreign pid, in any words:
                # the ruling is "contention refuses loudly, no
                # wait", and no exact start-path phrase was
                # ruled, so none is prescribed. A bare
                # not-ready, a generic timeout or a die that
                # names nobody all red.
                for my $cell (
                    [ 'a positively foreign sole listener',
                        sub { ( [ $q ], { $q => ['127.0.0.1'] } ) } ],
                    [ 'the foreign listener first, the own child beside it',
                        sub { my ( $cp, $cr ) = @_; ( [ $q, $cr ],
                            { $q => ['127.0.0.1'], $cr => ['127.0.0.1'] } ) } ],
                    [ 'the own child first, the foreign listener beside it',
                        sub { my ( $cp, $cr ) = @_; ( [ $cr, $q ],
                            { $q => ['127.0.0.1'], $cr => ['127.0.0.1'] } ) } ],
                    [ 'a wildcard foreign listener',
                        sub { ( [ $q ], { $q => ['0.0.0.0'] } ) } ],
                    [ 'a foreign listener whose address could not be read',
                        sub { ( [ $q ], {} ) } ],
                  )
                {
                    my ( $cell_name, $shape ) = @{$cell};
                    my ( $cp, $cr ) = $spawn_family->();
                    $stage_state->($cp);
                    my ( $listening, $map ) = $shape->( $cp, $cr );
                    @listeners = @{$listening};
                    $addrs     = $map;
                    my $ready = eval {
                        $ctx->{manager}->_web_runtime_ready( $cp, $port, '127.0.0.1' ) };
                    my $error   = $@ // '';
                    my $after   = $ctx->{manager}->web_state || {};
                    my $web_pid = $ctx->{files}->read('web_pid') // '';
                    local $TODO = 'adjacent follow-up: readiness contention/family boundary, not 546 AC';
                    ok( $cp && $cr && !defined $ready
                          && $error =~ /\b\Q$q\E\b/
                          && $waits == 0
                          && ( $after->{pid} || 0 ) != $q
                          && $web_pid !~ /\A\Q$q\E\s*\z/
                          && !( grep { $_ == $q } @cleaned ),
                        "readiness $name, $cell_name: contention dies naming the foreign pid, no decision wait, no record naming it, the foreign process never cleaned up" )
                      or diag 'ready=' . ( defined $ready ? ( $ready ? 1 : 0 ) : 'undef' )
                      . ' pid=' . ( $after->{pid} // 'none' )
                      . " web_pid=$web_pid q=$q waits=$waits error=$error";
                    $reap_family->( $cr, $cp );
                }
                # The caller: the restart loop must propagate
                # the refusal at once, never retry a port
                # somebody else holds. start_web is the seam
                # (a real spawn is the start paths' own cells
                # above); readiness, the retry loop and the
                # die are the product's.
                {
                    my ( $cp, $cr ) = $spawn_family->();
                    $stage_state->($cp);
                    @listeners = ($q);
                    $addrs     = { $q => ['127.0.0.1'] };
                    my $starts = 0;
                    local *Developer::Dashboard::RuntimeManager::start_web =
                      sub { $starts++; return $cp };
                    my $got = eval {
                        $ctx->{manager}->_restart_web_with_retry(
                            host => '127.0.0.1', port => $port, workers => 1 ) };
                    my $error = $@ // '';
                    local $TODO = 'adjacent follow-up: readiness contention caller';
                    ok( !defined $got && $error =~ /\b\Q$q\E\b/ && $starts == 1,
                        "restart caller $name: the contention die propagates naming the foreign pid, one start and no retry" )
                      or diag 'got=' . ( $got // 'undef' )
                      . " starts=$starts q=$q error=$error";
                    $reap_family->( $cr, $cp );
                }
                # Guards, each on its own fresh family.
                {
                    my ( $cp, $cr ) = $spawn_family->();
                    $stage_state->($cp);
                    my $standing = $ctx->{manager}->web_state || {};
                    @listeners = ($cp);
                    $addrs = { $cp => ['127.0.0.1'] };
                    my $ready = eval {
                        $ctx->{manager}->_web_runtime_ready( $cp, $port, '127.0.0.1' ) };
                    my $error = $@ // '';
                    my $after = $ctx->{manager}->web_state || {};
                    my $kept = 1;
                    for my $key ( keys %{$standing} ) {
                        next if $key eq 'updated_at';
                        $kept = 0
                          if !exists $after->{$key}
                          || $opaque->( $after->{$key} ) ne $opaque->( $standing->{$key} );
                    }
                    ok( $error eq '' && $ready && ( $after->{pid} || 0 ) == $cp && $kept,
                        "guard $name: the spawned listener itself reads ready with its product-written state intact" )
                      or diag 'ready=' . ( $ready ? 1 : 0 ) . ' pid='
                      . ( $after->{pid} // 'none' ) . " kept=$kept error=$error";
                    $reap_family->( $cr, $cp );
                }
                for my $cell (
                    [ 'the spawned serve own child',
                        sub { my ( $cp, $cr ) = @_; ( [ $cr ], { $cr => ['127.0.0.1'] } ) } ],
                    [ 'a foreign listener on another specific address beside the own child',
                        sub { my ( $cp, $cr ) = @_; ( [ $q, $cr ],
                            { $q => ['127.0.0.2'], $cr => ['127.0.0.1'] } ) } ],
                  )
                {
                    my ( $cell_name, $shape ) = @{$cell};
                    my ( $cp, $cr ) = $spawn_family->();
                    $stage_state->($cp);
                    my $cell_standing = $ctx->{manager}->web_state || {};
                    my ( $listening, $map ) = $shape->( $cp, $cr );
                    @listeners = @{$listening};
                    $addrs     = $map;
                    my $cell_ready = eval {
                        $ctx->{manager}->_web_runtime_ready( $cp, $port, '127.0.0.1' ) };
                    my $cell_error = $@ // '';
                    my $cell_after = $ctx->{manager}->web_state || {};
                    my $cell_web_pid = $ctx->{files}->read('web_pid') // '';
                    my $cell_kept = 1;
                    for my $key ( keys %{$cell_standing} ) {
                        # The token moves with the pid (479):
                        # keeping the wrapper's beside the
                        # child's pid would prove nobody. It
                        # is judged as the child's own below,
                        # never merely excused here.
                        next if $key =~ /\A(?:pid|updated_at|process_name|startticks|starttime)\z/;
                        $cell_kept = 0
                          if !exists $cell_after->{$key}
                          || $opaque->( $cell_after->{$key} )
                            ne $opaque->( $cell_standing->{$key} );
                    }
                    my %child_identity =
                      _identity_fields( $ctx->{manager}, $cr );
                    my $token_moved =
                      !%child_identity
                      || ( defined $child_identity{startticks}
                        ? ( $cell_after->{startticks} // '' )
                            eq $child_identity{startticks}
                        : ( $cell_after->{starttime} // '' )
                            eq ( $child_identity{starttime} // '' ) );
                    if ($has_listing) {
                        ok( $cell_error eq '' && $cell_ready && $token_moved
                              && ( $cell_after->{pid} || 0 ) == $cr
                              && $cell_web_pid =~ /\A\Q$cr\E\s*\z/
                              && ( $cell_after->{pid} || 0 ) != $q && $cell_kept,
                            "readiness $name, $cell_name: ready on the own child, both records naming it, the state intact" )
                          or diag 'ready=' . ( $cell_ready ? 1 : 0 ) . ' pid='
                          . ( $cell_after->{pid} // 'none' )
                          . " web_pid=$cell_web_pid r=$cr q=$q kept=$cell_kept error=$cell_error";
                    }
                    else {
                        # State intact whole here, pid and
                        # token included: nothing was proven,
                        # so nothing may be minted or moved.
                        my %standing_whole = %{$cell_standing};
                        my %after_whole    = %{$cell_after};
                        delete $standing_whole{updated_at};
                        delete $after_whole{updated_at};
                        my $state_exact =
                          $opaque->( \%after_whole ) eq $opaque->( \%standing_whole );
                        ok( $cell_error eq '' && !$cell_ready && $state_exact
                              && ( $cell_after->{pid} || 0 ) == $cp
                              && ( $cell_after->{pid} || 0 ) != $cr
                              && ( $cell_after->{pid} || 0 ) != $q
                              && $cell_web_pid =~ /\A\Q$cp\E\s*\z/,
                            "readiness $name, $cell_name: no identity listing, the unproven child never reads ready, no record naming it or the foreign pid, the state intact" )
                          or diag 'ready=' . ( $cell_ready ? 1 : 0 ) . ' pid='
                          . ( $cell_after->{pid} // 'none' )
                          . " web_pid=$cell_web_pid p=$cp r=$cr q=$q exact=$state_exact error=$cell_error";
                    }
                    $reap_family->( $cr, $cp );
                }
                # The family root in production. Start roots at
                # the spawned child, but readiness is handed
                # start_web's returned listener, which may be
                # a worker: here the state and the pid judged
                # are the worker r, and its own master p, an
                # ancestor and not a descendant, enumerates
                # late beside it. A fix rooting the family at
                # the judged pid alone loud-dies this working
                # serve. Which own pid the records name after
                # is not prescribed; ready, no die, and no
                # record naming the foreign pid are the pin.
                # Family root is Ryan judgement still owed;
                # this is the safe default, because the
                # alternative kills healthy serves.
                {
                    my ( $cp, $cr ) = $spawn_family->();
                    $stage_state->($cr);
                    @listeners = ( $cp, $cr );
                    $addrs = { $cp => ['127.0.0.1'], $cr => ['127.0.0.1'] };
                    my $ready = eval {
                        $ctx->{manager}->_web_runtime_ready( $cr, $port, '127.0.0.1' ) };
                    my $error = $@ // '';
                    my $after = $ctx->{manager}->web_state || {};
                    ok( $error eq '' && $ready
                          && ( ( $after->{pid} || 0 ) == $cp
                            || ( $after->{pid} || 0 ) == $cr ),
                        "readiness $name, returned worker with its own master enumerating late: a working serve reads ready, never a loud die" )
                      or diag 'ready=' . ( $ready ? 1 : 0 ) . ' pid='
                      . ( $after->{pid} // 'none' ) . " p=$cp r=$cr error=$error";
                    $reap_family->( $cr, $cp );
                }
            }
        }
        $reap_family->($q);
        close $sock;
    }
    # Composition with issue 479 (identity-gated serve
    # staging, merged on master while this branch stood),
    # pinned before the recomposition so the merge is judged
    # by tests and not by hope. Three shapes, each stated
    # against both trees. (1) The 479 starting record
    # (_write_web_starting_record on master) records pid,
    # token, kind, runtime and home and none of this
    # ticket's scope, and the foreground serve writes it as
    # its one running record, no second write replacing it:
    # composed unfixed, an own foreground serve is a legacy
    # listener to its own project and the gate above refuses
    # its own explicit and flagless read-only callers. On
    # this branch alone the foreground serve writes no
    # record at all, which is the same scopeless defect in
    # its older spelling, so the foreground cells run
    # unguarded and red here for that reason; the starting
    # record writer itself is 479-only, so its cells are
    # triggered by the method existing - composed code
    # carries the method and cannot skip them, and the skip
    # here names the pre-composition reason out loud.
    # (2) A same-scope workers-only change over a live
    # modern listener: this branch cleans the web files
    # before any foreign check (the CodeRabbit architecture
    # residue), then dies on the held port with the original
    # listener scopeless; 479 stands its standing-record
    # guard before the cleanup on the POSIX, Windows and
    # foreground roads. The pin is the composed answer
    # whichever guard speaks first: a loud refusal, the
    # standing record and pidfile byte-identical, and
    # nothing spawned beside the listener. (3) A dead
    # recorded master over an unproven live listener on the
    # recorded port, a shape no cell above stages: the
    # unconfirmed and legacy cells all stand a live recorded
    # pid, and the readiness cells judge a dead child at
    # readiness, never a caller. Here this branch's
    # discovery cleans the record away and 479's discovery
    # holds the record but returns nothing, its standing
    # guard passing an unproven listener, so either tree
    # unfixed lets the CLI commit an explicit --editor
    # marker a surviving worker could read live, then cleans
    # the record and dies on contention. The 546 answer:
    # explicit and flagless read-only callers are refused
    # before any marker, cleanup or spawn, never reuse and
    # never success JSON. A dead record with nothing on the
    # port still starts clean, so no fix may refuse every
    # dead record. Listeners, spawns and the process table
    # stand at the established seams above except the CLI
    # cell, where the socket, the preflight and the marker
    # save are the product's own; the pids are real
    # processes throughout, because both guards judge
    # liveness and parentage from the real table.
    {
        sub Local::Issue546ForegroundServer::run { return $_[0]->{run}->() }
        sub Local::Issue546ChildServer::start_daemon { return $_[0]->{daemon} }
        sub Local::Issue546ChildServer::serve_daemon { return $_[0]->{serve}->() }
        delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_ROOT};
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_STABILITY_POLLS}    = 3;
        local $ENV{DEVELOPER_DASHBOARD_RUNTIME_CONFIRMATION_POLLS} = 2;
        my $comp_fresh = sub {
            my (%opt)   = @_;
            my $fresh   = tempdir( CLEANUP => 1 );
            my $configs = File::Spec->catdir( $fresh, 'configs' );
            my $proj    = File::Spec->catdir( $fresh, 'proj' );
            make_path( $configs, File::Spec->catdir( $proj, '.git' ) );
            _wfile( File::Spec->catfile( $configs, 'config.json' ),
                qq|{"collectors":[{"name":"housekeeper","disable":1}]}\n|, 0644 );
            _wfile( File::Spec->catfile( $proj, '.developer-dashboard.json' ),
                qq|{"web":{"no_editor":false}}\n|, 0644 );
            $ENV{HOME} = $fresh;
            $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $configs;
            delete $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY};
            chdir $proj or die "chdir $proj: $!";
            my $ctx = $ctx_for->( $fresh, $proj );
            $ctx->{config}->save_global_web_settings( no_editor => 1 )
              if $opt{read_only};
            return ( $ctx, $fresh, $configs, $proj );
        };
        my $comp_socket = sub {
            my $sock = IO::Socket::INET->new(
                LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 1,
            ) or die "listen: $!";
            return ( $sock, $sock->sockport );
        };
        my $comp_sleeper = sub {
            # A sleeper that died on spawn stages a different
            # shape judged anyway, so life is read back here,
            # another taken where one was lost; a pid still
            # not running after that reds the cell's premise
            # by name, never aborts the suite.
            my $pid;
            for ( 1 .. 5 ) {
                $pid = Developer::Dashboard::GoRoutine::spawn(
                    [ $^X, '-e', 'while (1) { sleep 1 }' ], {} );
                for ( 1 .. 20 ) {
                    return $pid
                      if $pid
                      && Developer::Dashboard::GoRoutine::process_running($pid);
                    Time::HiRes::sleep(0.1);
                }
            }
            return $pid;
        };
        my $comp_reap = sub {
            for my $pid (@_) {
                next if !$pid;
                Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
                _bounded_wait($pid);
            }
        };
        # The three scope fields, spelled independently of
        # the product helpers that write them, as the schema
        # guard above spells them: the one policy file under
        # the configs directory by name, both roots by stat
        # identity with the directories the test made.
        # One directory under any spelling, never a string
        # alone and never inode 0: a canonicalised writer
        # (/private/var for /var on macOS) is the same
        # directory by device and inode, and where the
        # inode reads 0 (Windows) identity proves nothing,
        # so the canonical spelling decides there, case
        # folded as that filesystem folds it.
        my $comp_same_dir = sub {
            my ( $a, $b ) = @_;
            return 0 if !defined $a || !defined $b || $a eq '' || $b eq '';
            my @sa = stat $a;
            my @sb = stat $b;
            return ( $sa[0] == $sb[0] && $sa[1] == $sb[1] ) ? 1 : 0
              if @sa && @sb && $sa[1] && $sb[1];
            my $ca = File::Spec->canonpath($a);
            my $cb = File::Spec->canonpath($b);
            return ( $^O eq 'MSWin32' ? lc($ca) eq lc($cb) : $ca eq $cb )
              ? 1 : 0;
        };
        my $comp_full_scope = sub {
            my ( $state, $configs, $proj ) = @_;
            return 0 if ref($state) ne 'HASH';
            my $policy = ref( $state->{editor_policy_files} ) eq 'ARRAY'
              && @{ $state->{editor_policy_files} } == 1
              ? $state->{editor_policy_files}[0] : undef;
            return 0 if !defined $policy || ref $policy;
            # The policy file by its directory and name,
            # never its own inode: a hardlink in another
            # directory is one inode today and another file
            # after the atomic replace a save makes.
            my ( $volume, $dir, $name ) = File::Spec->splitpath($policy);
            return $name eq 'config.json'
              && $comp_same_dir->( File::Spec->catpath( $volume, $dir, '' ),
                $configs )
              && $comp_same_dir->( $state->{config_root}, $configs )
              && $comp_same_dir->( $state->{project_root}, $proj ) ? 1 : 0;
        };
        # A modern record is modern in both tickets: where
        # the 479 identity writer exists its fields stand in
        # the record through the product's own helper,
        # triggered on the method as the starting cells
        # trigger, because composed _write_web_state only
        # continues identity from a record already standing
        # and mints none into a fresh home. Without them a
        # refusal could speak for legacy or unconfirmed
        # reasons and green a guard that never spoke. A dead
        # master's identity is captured while it lived and
        # handed in, as the serve that wrote it captured it.
        my $comp_identity = sub {
            my ( $ctx, $pid ) = @_;
            return {}
              if !$ctx->{manager}->can('_record_identity_fields');
            return { $ctx->{manager}->_record_identity_fields( $pid, 'serve' ) };
        };
        my $comp_identity_stands = sub {
            my ( $ctx, $state ) = @_;
            return 1
              if !$ctx->{manager}->can('_record_identity_fields');
            return ref($state) eq 'HASH'
              && ( $state->{kind} // '' ) eq 'serve'
              && ( $state->{runtime} // '' ) eq $ctx->{paths}->state_root
              && ( $state->{home} // '' ) eq $ctx->{paths}->home
              && ( defined $state->{startticks}
                || defined $state->{starttime} ) ? 1 : 0;
        };
        my $comp_modern = sub {
            my ( $ctx, $port, $pid, $identity ) = @_;
            $identity = $comp_identity->( $ctx, $pid ) if !defined $identity;
            $ctx->{manager}->_write_web_state( {
                host => '127.0.0.1', port => $port, workers => 1, ssl => 0,
                status => 'running', pid => $pid,
                %{$identity},
                config_root         => $ctx->{paths}->config_root,
                project_root        => $ctx->{manager}->_project_identity,
                editor_policy_files => $ctx->{manager}->_editor_policy_files,
            } );
            $ctx->{files}->write( 'web_pid', "$pid\n" );
            return ( _bytes( $ctx->{files}->web_state ),
                _bytes( $ctx->{files}->web_pid ) );
        };
        # The established seams, counted: a spawn or a
        # teardown a refusal should never reach moves a
        # counter here, so no cell has to infer it.
        my $comp_seams = sub {
            my ( $opt, $call ) = @_;
            my $listeners = sub {
                return ref( $opt->{listeners} ) eq 'CODE'
                  ? $opt->{listeners}->()
                  : @{ $opt->{listeners} || [] };
            };
            no warnings 'redefine';
            local *Developer::Dashboard::RuntimeManager::is_windows = sub {
                return defined $opt->{windows} ? $opt->{windows}
                  : ( $^O eq 'MSWin32' ? 1 : 0 );
            };
            local *Developer::Dashboard::RuntimeManager::_ps_processes =
              sub { return () };
            local *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
              sub { return $listeners->() };
            local *Developer::Dashboard::RuntimeManager::_listener_addrs_for_port =
              sub { return { map { $_ => ['127.0.0.1'] } $listeners->() } };
            local *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
              sub { return 1 };
            local *Developer::Dashboard::RuntimeManager::_configured_websocket_port =
              sub { return undef };
            local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval =
              sub { return 0.01 };
            local *Developer::Dashboard::RuntimeManager::_background_web_command =
              sub { return ('perl') };
            local *Developer::Dashboard::RuntimeManager::_windows_background_web_command =
              sub { return ('perl.exe') };
            local *Developer::Dashboard::GoRoutine::spawn =
              sub { $opt->{spawned}++; return $opt->{spawn_pid} };
            local *Developer::Dashboard::RuntimeManager::_spawn_windows_background_command =
              sub { $opt->{spawned}++; return $opt->{spawn_pid} };
            local *Developer::Dashboard::RuntimeManager::_terminate_spawned_web_child =
              sub { $opt->{torn_down}++; return 0 };
            local *Developer::Dashboard::RuntimeManager::_close_inherited_fds =
              sub { return 1 };
            local *Developer::Dashboard::RuntimeManager::_start_websocket_companion =
              sub { return 1 };
            local *Developer::Dashboard::RuntimeManager::_stop_companion_before_web_end =
              sub { return 1 };
            return $call->();
        };
        # The same-request control beside every refusal:
        # the identical standing record at workers 1, the
        # request it was written for, is reused plainly -
        # its own pid back, nothing spawned. Attribution is
        # judged by this control, not by words alone: a fix
        # refusing every start over any record, or refusing
        # this record as legacy or unconfirmed, reds here
        # before the refusal cell can green it.
        my $comp_control = sub {
            my ( $ctx, $port, $standing_pid, $spawn_pid, $windows ) = @_;
            my $opt = { listeners => [$standing_pid],
                spawn_pid => $spawn_pid, spawned => 0, torn_down => 0 };
            $opt->{windows} = $windows if defined $windows;
            my $got = $comp_seams->( $opt, sub {
                return eval { $ctx->{manager}->start_web(
                    host => '127.0.0.1', port => $port, workers => 1, ssl => 0 ) };
            } );
            return ( $got, $@ // '', $opt );
        };
        my $comp_manager = sub {
            my ( $ctx, $builder ) = @_;
            return Developer::Dashboard::RuntimeManager->new(
                app_builder => $builder,
                config => $ctx->{config}, files => $ctx->{files},
                paths => $ctx->{paths},
                runner => Developer::Dashboard::CollectorRunner->new(
                    collectors => Developer::Dashboard::Collector->new(
                        paths => $ctx->{paths} ),
                    config => $ctx->{config}, files => $ctx->{files},
                    paths => $ctx->{paths} ),
            );
        };

        # The background child lifecycle, staged whole:
        # _run_web_child with no detach and no redirect, a
        # real bound socket for its daemon and the record
        # read while serve_daemon serves, so the running
        # record that replaces any starting one is the
        # record judged. A composition that scopes the
        # starting record and then replaces it scopeless
        # (master's running write carries the 479 identity
        # alone, this branch's the 546 scope alone) reds
        # here, where the starting cells alone would pass.
        my $comp_run_child = sub {
            my ( $ctx, $fresh ) = @_;
            my ( $sock, $port ) = $comp_socket->();
            my $served = 0;
            my $during;
            my $manager = $comp_manager->( $ctx, sub {
                return bless { daemon => $sock, serve => sub {
                    $served++;
                    $during = $ctx->{manager}->web_state;
                    return 1;
                } }, 'Local::Issue546ChildServer';
            } );
            open my $writer, '>', File::Spec->catfile( $fresh, 'startup.pipe' )
              or die "startup pipe: $!";
            local $ENV{DEVELOPER_DASHBOARD_WEB_SERVICE};
            local $ENV{DEVELOPER_DASHBOARD_WEB_HOST};
            local $ENV{DEVELOPER_DASHBOARD_WEB_PORT};
            local $ENV{DEVELOPER_DASHBOARD_WEB_WORKERS};
            local $ENV{DEVELOPER_DASHBOARD_WEB_SSL};
            my $opt = { listeners => [], spawned => 0, torn_down => 0 };
            my $rc  = $comp_seams->( $opt, sub {
                return eval { $manager->_run_web_child( $writer,
                    '127.0.0.1', $port,
                    detach => 0, redirect => 0, workers => 1, ssl => 0 ) };
            } );
            my $error = $@ // '';
            close $sock;
            return ( $rc, $error, $during, $port, $served );
        };

        # (1) The foreground serve, end to end at the
        # app_builder seam t/09 establishes: the record is
        # read while the serve serves, so a record written
        # before the title, before the build or before the
        # run all stand, and one written never, or written
        # scopeless, reds. Judged by fields and by the gate
        # itself: reuse cells alone would let a record that
        # happens to pass today lose a field tomorrow, and
        # fields alone would let the gate refuse its own
        # serve over a spelling.
        {
            my ( $ctx, $fresh, $configs, $proj ) = $comp_fresh->( read_only => 1 );
            my ( $sock, $port ) = $comp_socket->();
            close $sock;
            my $before = $ctx_for->( $fresh, $proj )->{config}
              ->web_settings->{no_editor};
            my $ran = 0;
            my $during;
            my $manager = $comp_manager->( $ctx, sub {
                return bless { run => sub {
                    $ran++;
                    $during = $ctx->{manager}->web_state;
                    return 1;
                } }, 'Local::Issue546ForegroundServer';
            } );
            my $opt = { listeners => [], spawned => 0, torn_down => 0 };
            my $got = $comp_seams->( $opt, sub {
                return eval { $manager->start_web( foreground => 1,
                    host => '127.0.0.1', port => $port, workers => 1, ssl => 0 ) };
            } );
            my $error = $@ // '';
            ok( $before == 1 && $ran == 1 && defined $got && $error eq '',
                'foreground composition premise: a read-only project, nothing standing, the serve itself ran' )
              or diag "before=$before ran=$ran error=$error";
            ok( $during && ( $during->{pid} // 0 ) == $$
                  && ( $during->{port} // 0 ) == $port
                  && ( $during->{status} // '' ) eq 'running'
                  && $comp_full_scope->( $during, $configs, $proj ),
                'foreground composition: the record standing while the own serve serves carries the full 546 scope, spelled independently' )
              or diag 'during=' . ( $during
                  ? join( ',', map { "$_=" . ( ref $during->{$_}
                        ? join( '|', @{ $during->{$_} } ) : $during->{$_} // 'undef' ) }
                        qw(pid status config_root project_root editor_policy_files) )
                  : 'no record at all' );
            # An absent record judges as the empty one: the
            # gate refuses it unconfirmed in exactly the
            # words a caller would meet, never a skip.
            my $judged = $during || {};
            for my $cell (
                [ 'an explicit --no-editor', 1,
                    { host => '127.0.0.1', port => $port, ssl => 0, no_editor => 1 } ],
                [ 'an explicit --editor at the same endpoint', 1,
                    { host => '127.0.0.1', port => $port, ssl => 0, no_editor => 0 } ],
                [ 'a flagless read-only caller', 0, undef ],
              )
            {
                my ( $name, $explicit, $request ) = @{$cell};
                my $lived = eval {
                    $ctx->{manager}->refuse_mismatched_config_listener(
                        $judged, $explicit, $request );
                    1;
                };
                my $refusal = $@ // '';
                ok( $lived,
                    "foreground composition: $name is never refused as legacy over the own foreground serve" )
                  or diag "refusal=$refusal";
            }
        }

        # (1, the background child) Unguarded, because the
        # lifecycle stands on both trees: this branch scopes
        # its running record, so the cell proves its own
        # staging green here and judges the composed merge
        # for the scope the identity write could displace.
        {
            my ( $ctx, $fresh, $configs, $proj ) = $comp_fresh->( read_only => 1 );
            my ( $rc, $error, $during, $port, $served ) =
              $comp_run_child->( $ctx, $fresh );
            ok( $served == 1 && defined $rc && $rc == 0 && $error eq '',
                'web child composition premise: the child bound its socket and served' )
              or diag 'rc=' . ( $rc // 'undef' ) . " served=$served error=$error";
            ok( $during && ( $during->{pid} // 0 ) == $$
                  && ( $during->{port} // 0 ) == $port
                  && ( $during->{status} // '' ) eq 'running'
                  && $comp_full_scope->( $during, $configs, $proj ),
                'web child composition: the running record standing while the child serves carries the full 546 scope, spelled independently' )
              or diag 'during=' . ( $during
                  ? join( ',', map { "$_=" . ( ref $during->{$_}
                        ? join( '|', @{ $during->{$_} } ) : $during->{$_} // 'undef' ) }
                        qw(pid port status config_root project_root editor_policy_files) )
                  : 'no record at all' );
        }

        # (1, the 479 writer itself) The starting record a
        # staging helper stands under before its running
        # record replaces it. Triggered by the method
        # existing, as stated above: pre-composition this
        # branch has no such writer and the skip says so;
        # composed code has it and the cells run, so the
        # skip can never mask the composed defect. Both
        # tickets' fields in one record: a composition that
        # buys the 546 scope by dropping the 479 identity
        # reds here too. The token itself stands unjudged,
        # because 479 writes it best effort where no listing
        # can be read.
      SKIP: {
            skip 'pre-composition: this branch has no _write_web_starting_record; the method existing triggers these cells composed',
              4
              if !Developer::Dashboard::RuntimeManager->can(
                '_write_web_starting_record' );
            my ( $ctx, $fresh, $configs, $proj ) = $comp_fresh->( read_only => 1 );
            my ( $sock, $port ) = $comp_socket->();
            close $sock;
            $ctx->{manager}->_write_web_starting_record(
                '127.0.0.1', $port, 1, 0 );
            my $state = $ctx->{manager}->web_state || {};
            ok( ( $state->{pid} // 0 ) == $$
                  && ( $state->{host} // '' ) eq '127.0.0.1'
                  && ( $state->{port} // 0 ) == $port
                  && ( $state->{workers} // 0 ) == 1
                  && ( $state->{status} // '' ) eq 'starting'
                  && ( $state->{kind} // '' ) eq 'serve'
                  && defined $state->{runtime} && defined $state->{home},
                'starting record premise: the 479 identity stands, pid, starting, kind, runtime and home' )
              or diag join( ',', map { "$_=" . ( $state->{$_} // 'undef' ) }
                    qw(pid status kind runtime home) );
            ok( $comp_full_scope->( $state, $configs, $proj ),
                'starting record: the full 546 scope stands beside the 479 identity, spelled independently' )
              or diag join( ',', map { "$_=" . ( ref $state->{$_}
                        ? join( '|', @{ $state->{$_} } ) : $state->{$_} // 'undef' ) }
                    qw(config_root project_root editor_policy_files) );
            my $explicit = eval {
                $ctx->{manager}->refuse_mismatched_config_listener(
                    $state, 1,
                    { host => '127.0.0.1', port => $port, ssl => 0, no_editor => 1 } );
                1;
            };
            my $explicit_error = $@ // '';
            my $flagless = eval {
                $ctx->{manager}->refuse_mismatched_config_listener($state); 1;
            };
            my $flagless_error = $@ // '';
            ok( $explicit && $flagless,
                'starting record: neither an explicit choice nor a flagless read-only caller is refused as legacy over the own starting serve' )
              or diag "explicit=$explicit_error flagless=$flagless_error";
            # Both tickets in the child's running record
            # too: the merge of the two writes (identity on
            # master, scope here) may drop either half, and
            # each half alone leaves a serve some guard
            # refuses or no stop can prove.
            my ( $cctx, $cfresh, $cconfigs, $cproj ) =
              $comp_fresh->( read_only => 1 );
            my ( undef, $cerror, $cduring, $cport, $cserved ) =
              $comp_run_child->( $cctx, $cfresh );
            ok( $cserved == 1 && $cduring
                  && ( $cduring->{kind} // '' ) eq 'serve'
                  && defined $cduring->{runtime} && defined $cduring->{home}
                  && $comp_full_scope->( $cduring, $cconfigs, $cproj ),
                'web child composition: the running record carries the 479 identity and the 546 scope together' )
              or diag "served=$cserved error=$cerror during="
              . ( $cduring
                  ? join( ',', map { "$_=" . ( ref $cduring->{$_}
                        ? join( '|', @{ $cduring->{$_} } ) : $cduring->{$_} // 'undef' ) }
                        qw(kind runtime home config_root project_root editor_policy_files) )
                  : 'no record at all' );
        }

        # (2) The workers-only change, both background roads
        # where the table can be read for both, as the
        # adoption cells above choose their branches, and
        # the foreground road beside them. The record names
        # a real sleeper, never this test: a foreground guard
        # rightly exempts the serve being started, so a
        # record naming the caller would stage nothing.
        {
            my @branches = -r '/proc/self/stat'
              ? ( [ 'posix', 0 ], [ 'windows', 1 ] )
              : $^O eq 'MSWin32' ? ( [ 'windows', 1 ] ) : ( [ 'posix', 0 ] );
            for my $branch (@branches) {
                my ( $name, $windows ) = @{$branch};
                my ( $ctx, $fresh, $configs, $proj ) =
                  $comp_fresh->( read_only => 1 );
                my ( $sock, $port ) = $comp_socket->();
                my $standing_pid = $comp_sleeper->();
                my $spawn_pid    = $comp_sleeper->();
                my ( $state_bytes, $pid_bytes ) =
                  $comp_modern->( $ctx, $port, $standing_pid );
                my $standing = $ctx->{manager}->web_state || {};
                my $live_before =
                  Developer::Dashboard::GoRoutine::process_running($standing_pid)
                  && Developer::Dashboard::GoRoutine::process_running($spawn_pid);
                my ( $control, $control_error, $control_opt ) =
                  $comp_control->( $ctx, $port, $standing_pid, $spawn_pid,
                    $windows );
                my $opt = { listeners => [$standing_pid], windows => $windows,
                    spawn_pid => $spawn_pid, spawned => 0, torn_down => 0 };
                my $got = $comp_seams->( $opt, sub {
                    return eval { $ctx->{manager}->start_web(
                        host => '127.0.0.1', port => $port, workers => 2, ssl => 0 ) };
                } );
                my $error = $@ // '';
                ok( $standing_pid && $spawn_pid && $standing_pid != $spawn_pid
                      && $live_before
                      && defined $state_bytes && length $state_bytes
                      && ( $standing->{pid} // 0 ) == $standing_pid
                      && ( $standing->{workers} // 0 ) == 1
                      && $comp_identity_stands->( $ctx, $standing )
                      && $comp_full_scope->( $standing, $configs, $proj ),
                    "workers change $name premise: a live modern own-scope listener at workers 1, both sleepers read back running, the 479 identity standing where its writer exists, the request workers 2 alone" )
                  or diag "live=$live_before state=$state_bytes";
                ok( defined $control && $control == $standing_pid
                      && $control_opt->{spawned} == 0 && $control_error eq '',
                    "workers change $name control: the same record at workers 1 is reused plainly, its own pid back and nothing spawned, so the refusal below is the change and never the record" )
                  or diag 'control=' . ( $control // 'undef' )
                  . " spawned=$control_opt->{spawned} error=$control_error";
                ok( !defined $got
                      && $error =~ /retained|still standing|already running|standing listener|stop it first/i,
                    "workers change $name: the change over the live listener refuses loudly, no pid returned" )
                  or diag 'got=' . ( $got // 'undef' ) . " error=$error";
                ok( ( _bytes( $ctx->{files}->web_state ) // '' ) eq $state_bytes
                      && ( _bytes( $ctx->{files}->web_pid ) // '' ) eq $pid_bytes,
                    "workers change $name: the standing record and pidfile stand byte-identical, never cleaned then rejected scopeless" )
                  or diag 'state after='
                  . ( _bytes( $ctx->{files}->web_state ) // 'gone' );
                ok( $opt->{spawned} == 0 && $opt->{torn_down} == 0,
                    "workers change $name: nothing is spawned beside the standing listener" )
                  or diag "spawned=$opt->{spawned} torn_down=$opt->{torn_down}";
                $comp_reap->( $standing_pid, $spawn_pid );
                close $sock;
            }
            my ( $ctx, $fresh, $configs, $proj ) = $comp_fresh->( read_only => 1 );
            my ( $sock, $port ) = $comp_socket->();
            my $standing_pid = $comp_sleeper->();
            my ( $state_bytes, $pid_bytes ) =
              $comp_modern->( $ctx, $port, $standing_pid );
            my $standing = $ctx->{manager}->web_state || {};
            my $live_before =
              Developer::Dashboard::GoRoutine::process_running($standing_pid);
            # A foreground serve never reuses, so its
            # same-request control is the background request
            # the record was written for, run first: the
            # record is accepted modern before the foreground
            # change is refused over it.
            my ( $control, $control_error, $control_opt ) =
              $comp_control->( $ctx, $port, $standing_pid, $standing_pid );
            my $built = 0;
            my $manager = $comp_manager->( $ctx,
                sub { $built++; die "app_builder reached\n" } );
            my $opt = { listeners => [$standing_pid], spawned => 0, torn_down => 0 };
            my $got = $comp_seams->( $opt, sub {
                return eval { $manager->start_web( foreground => 1,
                    host => '127.0.0.1', port => $port, workers => 2, ssl => 0 ) };
            } );
            my $error = $@ // '';
            ok( $live_before && defined $state_bytes && length $state_bytes
                  && ( $standing->{pid} // 0 ) == $standing_pid
                  && ( $standing->{workers} // 0 ) == 1
                  && $comp_identity_stands->( $ctx, $standing )
                  && $comp_full_scope->( $standing, $configs, $proj ),
                'workers change foreground premise: a live modern own-scope listener at workers 1, read back running, the 479 identity standing where its writer exists' )
              or diag "live=$live_before state=$state_bytes";
            ok( defined $control && $control == $standing_pid
                  && $control_opt->{spawned} == 0 && $control_error eq '',
                'workers change foreground control: the same record at workers 1 is reused plainly first, so the foreground refusal is the second serve and never the record' )
              or diag 'control=' . ( $control // 'undef' )
              . " spawned=$control_opt->{spawned} error=$control_error";
            ok( !defined $got && $error !~ /app_builder reached/
                  && $error =~ /retained|still standing|already running|standing listener|stop it first/i,
                'workers change foreground: a foreground serve over the live modern listener refuses by name' )
              or diag 'got=' . ( $got // 'undef' ) . " error=$error";
            ok( ( _bytes( $ctx->{files}->web_state ) // '' ) eq $state_bytes
                  && ( _bytes( $ctx->{files}->web_pid ) // '' ) eq $pid_bytes,
                'workers change foreground: the standing record and pidfile stand byte-identical' )
              or diag 'state after='
              . ( _bytes( $ctx->{files}->web_state ) // 'gone' );
            ok( $built == 0,
                'workers change foreground: no second serve is even built beside the listener' )
              or diag "built=$built";
            $comp_reap->($standing_pid);
            close $sock;
        }

        # (3) The dead master over an unproven live listener.
        # The explicit road is the real CLI, because the
        # marker save is the harm and only the CLI saves it:
        # the socket is real and held by a plain sleeper of
        # its own, never this test - a holder that is the
        # CLI's own ancestor, carrying this run's title and
        # environ, is a family question no cell here should
        # lean on - the recorded master a real process
        # reaped, the record modern own scope, so nothing
        # but the dead pid and the unproven holder can
        # decide it. The flagless road is direct at the
        # seams, counted. Which guard speaks, and in what
        # words beyond naming the standing, dead or
        # unproven shape, is not prescribed, and loudness
        # stands in its own cell beside the safety cells: a
        # contention die after the marker is loud and still
        # reds the marker and the record. Byte-identical is
        # the refusal shape on purpose, here and above: the
        # 479 guard dies before anything is cleaned, and a
        # refusal that rewrites the record it refuses over
        # has committed something. A flagless editable
        # caller over this shape stands unjudged, Ryan
        # judgement owed: it asks for no choice, and
        # whether it meets this refusal or the ordinary
        # contention die is not this ticket's safety line.
        {
            # A reaped pid is a number the platform may
            # reissue at once, Windows eagerly, and a live
            # stranger wearing it stages a standing master,
            # not a dead one. Every live process a cell
            # needs is therefore spawned first, and the dead
            # pid is read back not running before it is
            # recorded, another taken where it was reissued.
            my $dead_for = sub {
                my ($ctx) = @_;
                my ( $dead, $identity );
                for ( 1 .. 20 ) {
                    # Identity captured while it lived, as the
                    # serve that wrote the record captured it:
                    # a dead master whose record never carried
                    # a token is a legacy shape, not this one.
                    $dead     = $comp_sleeper->();
                    $identity = $comp_identity->( $ctx, $dead );
                    $comp_reap->($dead);
                    last if !Developer::Dashboard::GoRoutine::process_running($dead);
                }
                return ( $dead, $identity );
            };
            my $holder_for = sub {
                my ($fresh) = @_;
                my $script = File::Spec->catfile( $fresh, 'holder.pl' );
                my $ready  = File::Spec->catfile( $fresh, 'holder.port' );
                _wfile( $script, join( "\n",
                    'use IO::Socket::INET;',
                    'my $s = IO::Socket::INET->new( LocalAddr => q{127.0.0.1},',
                    '    LocalPort => 0, Listen => 1 ) or die $!;',
                    'open my $fh, q{>}, $ARGV[0] or die $!;',
                    'print {$fh} $s->sockport;',
                    'close $fh;',
                    'while (1) { sleep 1 }', '' ), 0644 );
                my $pid = Developer::Dashboard::GoRoutine::spawn(
                    [ $^X, $script, $ready ], {} );
                my $port;
                for ( 1 .. 300 ) {
                    my $bytes = _bytes($ready);
                    if ( defined $bytes && $bytes =~ /\A(\d+)\z/ ) {
                        $port = $1 + 0;
                        last;
                    }
                    Time::HiRes::sleep(0.1);
                }
                die "holder never bound\n" if !$port;
                return ( $pid, $port );
            };
            for my $cell (
                [ '--editor', 1, 'a read-only caller opening the gate' ],
                [ '--no-editor', 0, 'an editable caller closing it' ],
              )
            {
                my ( $flag, $choice, $who ) = @{$cell};
                my ( $ctx, $fresh, $configs, $proj ) =
                  $comp_fresh->( read_only => $choice );
                my ( $holder, $port ) = $holder_for->($fresh);
              SKIP: {
                # The holder bound a real socket, but nothing
                # yet proves the product's own listener lookup
                # can see it on this leg: where netstat or lsof
                # is restricted, unfixed and correctly fixed
                # code can both reach contention and the cell
                # judges nothing. Premise first, per leg, or a
                # skip by name.
                my @seen;
                for ( 1 .. 10 ) {
                    @seen = eval {
                        $ctx->{manager}->_listener_pids_for_port($port) };
                    last if grep { $_ == $holder } @seen;
                    Time::HiRes::sleep(0.2);
                }
                if ( !grep { $_ == $holder } @seen ) {
                    $comp_reap->($holder);
                    skip "dead master CLI $flag: this leg's listener lookup cannot see the holder pid on its own port, so the shape cannot be staged here",
                      5;
                }
                # The live control first: the holder recorded
                # as the modern master it could have been, the
                # same request reused plainly, so the refusal
                # below is the dead master and never the record.
                $comp_modern->( $ctx, $port, $holder );
                my ( $control, $control_error, $control_opt ) =
                  $comp_control->( $ctx, $port, $holder, $holder );
                my ( $dead, $dead_identity ) = $dead_for->($ctx);
                my $dead_still = !Developer::Dashboard::GoRoutine::process_running($dead);
                my $holder_live =
                  Developer::Dashboard::GoRoutine::process_running($holder);
                my ( $state_bytes, $pid_bytes ) =
                  $comp_modern->( $ctx, $port, $dead, $dead_identity );
                my $standing = $ctx->{manager}->web_state || {};
                my $before = $ctx_for->( $fresh, $proj )->{config}
                  ->web_settings->{no_editor};
                my ( $out, $err, $exit ) =
                  $cli_serve->( $proj, $port, $flag );
                $exit = defined $exit ? $exit : 0;
                my $after = $ctx_for->( $fresh, $proj )->{config}
                  ->web_settings->{no_editor};
                ok( defined $control && $control == $holder
                      && $control_opt->{spawned} == 0 && $control_error eq '',
                    "dead master CLI $flag control: the holder recorded live and modern at workers 1 is reused plainly, so the refusal below is the dead master and never the record" )
                  or diag 'control=' . ( $control // 'undef' )
                  . " spawned=$control_opt->{spawned} error=$control_error";
                ok( $before == $choice && $dead != $$ && $dead != $holder
                      && $dead_still && $holder != $$ && $holder_live
                      && ( grep { $_ == $holder } @seen )
                      && $comp_identity_stands->( $ctx, $standing )
                      && defined $state_bytes,
                    "dead master CLI $flag premise: $who, a reaped recorded master read back dead with its live-captured identity standing, a plain sleeper holding the recorded port unproven and named by the product listener lookup" );
                ok( $exit != 0 && $out !~ /"pid"\s*:/
                      && "$out$err" =~ /retained|still standing|already running|unconfirm|unprov|not proven|cannot be proven|dead|gone|surviv|stop it first/i,
                    "dead master CLI: an explicit $flag over the unproven listener dies loudly, no success JSON" )
                  or diag "exit=$exit out=$out err=$err";
                ok( $after == $choice,
                    "dead master CLI $flag: no explicit choice was committed for a surviving worker to read live" )
                  or diag "before=$before after=$after err=$err";
                ok( ( _bytes( $ctx->{files}->web_state ) // '' ) eq $state_bytes
                      && ( _bytes( $ctx->{files}->web_pid ) // '' ) eq $pid_bytes,
                    "dead master CLI $flag: the record stands byte-identical, the socket never left scopeless" )
                  or diag 'state after='
                  . ( _bytes( $ctx->{files}->web_state ) // 'gone' );
                $comp_reap->($holder);
              }
            }
            {
                my ( $ctx, $fresh, $configs, $proj ) =
                  $comp_fresh->( read_only => 1 );
                my ( $sock, $port ) = $comp_socket->();
                my $standing_pid = $comp_sleeper->();
                my $spawn_pid    = $comp_sleeper->();
                $comp_modern->( $ctx, $port, $standing_pid );
                my ( $control, $control_error, $control_opt ) =
                  $comp_control->( $ctx, $port, $standing_pid, $spawn_pid );
                my ( $dead, $dead_identity ) = $dead_for->($ctx);
                my $dead_still   = !Developer::Dashboard::GoRoutine::process_running($dead);
                my $live_before =
                  Developer::Dashboard::GoRoutine::process_running($standing_pid)
                  && Developer::Dashboard::GoRoutine::process_running($spawn_pid);
                my ( $state_bytes, $pid_bytes ) =
                  $comp_modern->( $ctx, $port, $dead, $dead_identity );
                my $standing = $ctx->{manager}->web_state || {};
                my $opt = { listeners => [$standing_pid],
                    spawn_pid => $spawn_pid, spawned => 0, torn_down => 0 };
                my $got = $comp_seams->( $opt, sub {
                    return eval { $ctx->{manager}->start_web(
                        host => '127.0.0.1', port => $port, workers => 1, ssl => 0 ) };
                } );
                my $error = $@ // '';
                ok( $dead_still && $live_before
                      && $dead != $standing_pid && $dead != $spawn_pid
                      && $comp_identity_stands->( $ctx, $standing ),
                    'dead master flagless premise: the recorded master read back dead with its live-captured identity standing, the listener and the spawn sleeper both read back running' )
                  or diag "dead_still=$dead_still live=$live_before state=$state_bytes";
                ok( defined $control && $control == $standing_pid
                      && $control_opt->{spawned} == 0 && $control_error eq '',
                    'dead master flagless control: the listener recorded live and modern at workers 1 is reused plainly, so the refusal below is the dead master and never the record' )
                  or diag 'control=' . ( $control // 'undef' )
                  . " spawned=$control_opt->{spawned} error=$control_error";
                ok( !defined $got
                      && $error =~ /retained|still standing|already running|unconfirm|unprov|not proven|cannot be proven|dead|gone|surviv|stop it first/i,
                    'dead master flagless: a read-only caller is refused over the unproven listener, never reuse' )
                  or diag 'got=' . ( $got // 'undef' ) . " error=$error";
                ok( ( _bytes( $ctx->{files}->web_state ) // '' ) eq $state_bytes
                      && ( _bytes( $ctx->{files}->web_pid ) // '' ) eq $pid_bytes,
                    'dead master flagless: the record stands byte-identical' )
                  or diag 'state after='
                  . ( _bytes( $ctx->{files}->web_state ) // 'gone' );
                ok( $opt->{spawned} == 0 && $opt->{torn_down} == 0,
                    'dead master flagless: nothing is spawned beside the unproven listener' )
                  or diag "spawned=$opt->{spawned} torn_down=$opt->{torn_down}";
                $comp_reap->( $standing_pid, $spawn_pid );
                close $sock;
            }
            # The guard: the same dead record with nothing on
            # the port is the established clean start. The
            # listener seam answers nobody until the spawn,
            # then the spawned pid, so the shape a fix refuses
            # above is never staged here by accident.
            {
                my ( $ctx, $fresh, $configs, $proj ) =
                  $comp_fresh->( read_only => 1 );
                my ( $sock, $port ) = $comp_socket->();
                close $sock;
                my ( $dead, $dead_identity ) = $dead_for->($ctx);
                my $dead_still = !Developer::Dashboard::GoRoutine::process_running($dead);
                $comp_modern->( $ctx, $port, $dead, $dead_identity );
                my $opt = { spawn_pid => $$, spawned => 0, torn_down => 0 };
                $opt->{listeners} = sub { return $opt->{spawned} ? ($$) : () };
                my $got = $comp_seams->( $opt, sub {
                    return eval { $ctx->{manager}->start_web(
                        host => '127.0.0.1', port => $port, workers => 1, ssl => 0 ) };
                } );
                my $error = $@ // '';
                my $state = $ctx->{manager}->web_state || {};
                ok( $dead_still && defined $got && $got == $$ && $opt->{spawned} == 1
                      && ( $state->{pid} // 0 ) == $$
                      && $comp_full_scope->( $state, $configs, $proj ),
                    'guard: a dead record with nothing on the port still starts clean and writes the full scope' )
                  or diag 'got=' . ( $got // 'undef' )
                  . " spawned=$opt->{spawned} error=$error";
            }
        }
        chdir $home or die "chdir $home: $!";
    }

    $no_env->();
    $ENV{HOME} = $home;
    chdir $home or die "chdir $home: $!";
}

# Issue 612/630 composition seams (546 seam map,
# 8babcab9): the day's master added three dispatch
# roads this file never staged - dd_play judged before
# the source/edit/action matchers, dd_render before
# them on GET, dd_autosave on edit and root - plus
# marker separation in the one query parser and
# port-aware same-site. Reading found no ungated road;
# these cells judge them, so a green proof is evidence
# and not absence. Saved CODE rendering through
# dd_render is scope A and runs in both modes; a skill
# page, an ajax forward, a save and a caller token
# never do in read-only. The root autosave with no
# instruction answers its 400 ack before the gate
# today: no execution and nothing stored is the AC
# fact pinned, named 403 versus 400 ack is Ryan
# judgement still owed, not prescribed here.
{
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $sep = ':' . ( '-' x 80 ) . ":\n";
    $config->save_global_web_settings( no_editor => 0 );
    $store->save_page( Developer::Dashboard::PageDocument->new(
        id => 'seam546', title => 'Seam',
        layout => { body => '<div>seam-546-body</div>' } ) );
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: Run\n${sep}BOOKMARK: team546/action/run\n${sep}HTML: seam-run-body\n" ) );
    $store->save_page( Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: Edit\n${sep}BOOKMARK: team546/edit\n${sep}HTML: seam-nested-edit-body\n${sep}CODE1: "
          . _counter_code( 'seam-edit.runs', 'SEAM_EDIT_RAN' ) ) );
    _wfile( File::Spec->catfile( $paths->dashboards_root, 'fwd-seam-ajax' ),
        "/ajax/probe.txt?type=text\n", 0644 );
    my $play = sub {
        my ( $id, $marker, $counter ) = @_;
        my $instruction =
            "TITLE: Play\n${sep}BOOKMARK: $id\n${sep}HTML: $marker\n${sep}CODE1: "
          . _counter_code( $counter, 'SEAM_PLAY_RAN' );
        return _req( $app, path => "/app/$id", method => 'POST',
            query => 'dd_play=1',
            body => 'mode=render&instruction=' . uri_escape($instruction) );
    };
    my $autosave = sub {
        my ($marker) = @_;
        my $instruction =
            "TITLE: Seam\n${sep}BOOKMARK: seam546\n${sep}HTML: $marker\n${sep}CODE1: "
          . _counter_code( 'seam-auto.runs', 'SEAM_AUTO_RAN' );
        return _req( $app, path => '/app/seam546/edit', method => 'POST',
            body => 'dd_autosave=1&instruction=' . uri_escape($instruction) );
    };

    # Normal controls: every road acts, autosave alone
    # storing without ever executing its CODE.
    {
        my $before = _count('seam-auto.runs');
        my ( $code, $body ) = $autosave->('seam-auto-546-body');
        ok( $code == 200 && $body =~ /"saved"\s*:\s*1/
              && ( _bytes( $store->page_file('seam546') ) // '' ) =~ /seam-auto-546-body/
              && _count('seam-auto.runs') == $before,
            'dd_autosave edit, control: normal mode stores, acks saved, and the CODE never runs' )
          or diag "code=$code body=$body";
    }
    for my $cell (
        [ 'plain', 'seam546', 'seam-play-546-body', 'seam-play.runs' ],
        [ 'nested action-shaped', 'team546/action/run',
            'seam-play-run-body', 'seam-play-run.runs' ],
      )
    {
        my ( $name, $id, $marker, $counter ) = @{$cell};
        my $before = _count($counter);
        my ( $code, $body ) = _attempt( sub { $play->( $id, $marker, $counter ) } );
        ok( $code == 200 && _count($counter) > $before
              && ( _bytes( $store->page_file($id) ) // '' ) =~ /\Q$marker\E/,
            "dd_play $name, control: normal mode saves the full id and renders it" )
          or diag "code=$code count=" . _count($counter)
          . " before=$before body=" . substr( $body, 0, 200 );
    }
    {
        my ( $code, $body ) = _req( $app, path => '/app/route-skill/index',
            query => 'dd_render=1' );
        ok( $code == 200 && $body =~ /Skill Index/,
            'dd_render skill page, control: normal mode renders it' )
          or diag "code=$code body=" . substr( $body, 0, 200 );
        my $before = _count('ajax.runs');
        ( $code, $body ) = _req( $app, path => '/app/fwd-seam-ajax',
            query => 'dd_render=1' );
        ok( $code == 200 && _count('ajax.runs') == $before + 1,
            'dd_render forward to ajax, control: normal mode redispatched handler runs' )
          or diag "code=$code count=" . _count('ajax.runs') . " before=$before";
    }
    my $port_req = sub {
        my ($origin) = @_;
        my $r = $app->handle( path => '/ajax/probe.txt', method => 'POST',
            body => 'type=text', remote_addr => '127.0.0.1',
            headers => { host => '127.0.0.1:18999', origin => $origin } );
        my $body = $r->[2];
        if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
            my $out = '';
            $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
            $body = $out;
        }
        return ( $r->[0], defined $body ? $body : '' );
    };
    {
        my $before = _count('ajax.runs');
        my ( $code, $body ) = _attempt( sub { $port_req->('http://127.0.0.1:18999') } );
        ok( $code == 200 && _count('ajax.runs') == $before + 1,
            '630 own name own port POST ajax, control: the dashboard itself still acts' )
          or diag "code=$code body=" . substr( $body, 0, 160 );
        $before = _count('ajax.runs');
        ( $code, $body ) = _attempt( sub { $port_req->('http://127.0.0.1:9999') } );
        ok( $code == 403 && _count('ajax.runs') == $before && $body !~ /AJAX_RAN/,
            '630 own name wrong port POST ajax: another localhost service is foreign, refused, nothing runs' )
          or diag "code=$code count=" . _count('ajax.runs') . " before=$before";
    }
    my @marker_tokens = (
        [ 'marker beside token', 'dd_render=1&token=' . uri_escape($page_token) ],
        [ 'semicolon marker before token', 'dd_play=1;token=' . uri_escape($page_token) ],
        [ 'semicolon marker after token', 'token=' . uri_escape($page_token) . ';dd_render=1' ],
    );
    for my $phase ( 'normal', 'read-only' ) {
        $config->save_global_web_settings( no_editor => $phase eq 'read-only' ? 1 : 0 );
        for my $cell (@marker_tokens) {
            my ( $name, $query ) = @{$cell};
            my $before = _count('page-token.runs');
            my ( $code, $body ) = _attempt( sub {
                _req( $app, path => '/', query => $query ) } );
            ok( $code >= 400 && $code <= 499
                  && _count('page-token.runs') == $before
                  && $body !~ /PAGE_TOKEN_RAN/,
                "612 parser $name: $phase caller CODE token never runs" )
              or diag "code=$code count=" . _count('page-token.runs')
              . " before=$before body=" . substr( $body, 0, 200 );
        }
        # Scope A through the new marker, both modes: a
        # saved coded page, and a nested edit-shaped one
        # rendered as the page it is, never the editor.
        my $before = _count('coded.runs');
        my ( $code, $body ) = _req( $app, path => '/app/coded', query => 'dd_render=1' );
        ok( $code == 200 && _count('coded.runs') > $before,
            "dd_render saved CODE guard: $phase configured rendering unchanged" )
          or diag "code=$code count=" . _count('coded.runs') . " before=$before";
        $before = _count('seam-edit.runs');
        ( $code, $body ) = _req( $app, path => '/app/team546/edit',
            query => 'dd_render=1' );
        ok( $code == 200 && $body =~ /seam-nested-edit-body/
              && $body !~ /instruction-form/
              && _count('seam-edit.runs') > $before,
            "dd_render nested edit-shaped saved page: $phase renders the page whole, never the editor" )
          or diag "code=$code count=" . _count('seam-edit.runs')
          . " before=$before body=" . substr( $body, 0, 200 );
    }

    # Read-only stands from the phase loop. The identical
    # saving and executing requests, refused by name,
    # disk and counters untouched.
    for my $cell (
        [ 'plain', 'seam546', 'seam-hostile-546-body', 'seam-play.runs' ],
        [ 'nested action-shaped', 'team546/action/run',
            'seam-hostile-run-body', 'seam-play-run.runs' ],
      )
    {
        my ( $name, $id, $marker, $counter ) = @{$cell};
        my $before = _count($counter);
        my $disk   = _bytes( $store->page_file($id) );
        my ( $code, $body ) = _attempt( sub { $play->( $id, $marker, $counter ) } );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && _count($counter) == $before
              && ( _bytes( $store->page_file($id) ) // '' ) eq ( $disk // '' ),
            "dd_play $name: read-only refuses by name, nothing saves or executes" )
          or diag "code=$code count=" . _count($counter)
          . " before=$before body=" . substr( $body, 0, 200 );
    }
    {
        my $disk = _bytes( $store->page_file('seam546') );
        my ( $code, $body ) = $autosave->('seam-hostile-auto-body');
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && ( _bytes( $store->page_file('seam546') ) // '' ) eq ( $disk // '' ),
            'dd_autosave edit: read-only refuses by name and the disk stands byte-identical' )
          or diag "code=$code body=" . substr( $body, 0, 200 );
        my $instruction =
            "TITLE: Seam\n${sep}BOOKMARK: seam546\n${sep}HTML: seam-hostile-root-body\n";
        ( $code, $body ) = _req( $app, path => '/', method => 'POST',
            body => 'dd_autosave=1&instruction=' . uri_escape($instruction) );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && ( _bytes( $store->page_file('seam546') ) // '' ) eq ( $disk // '' ),
            'dd_autosave root with instruction: read-only refuses by name, nothing stored' )
          or diag "code=$code body=" . substr( $body, 0, 200 );
        ( $code, $body ) = _req( $app, path => '/', method => 'POST',
            body => 'dd_autosave=1' );
        ok( $code >= 400 && $code <= 499 && $body !~ /"saved"\s*:\s*1/
              && ( _bytes( $store->page_file('seam546') ) // '' ) eq ( $disk // '' ),
            'dd_autosave root missing instruction: read-only 4xx, never saved, nothing stored (400 ack versus named 403, Ryan judgement owed)' )
          or diag "code=$code body=" . substr( $body, 0, 200 );
        ( $code, $body ) = _req( $app, path => '/app/route-skill/index',
            query => 'dd_render=1' );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && $body !~ /Skill Index/,
            'dd_render skill page: read-only refuses by name, the marker buys no skill road' )
          or diag "code=$code body=" . substr( $body, 0, 200 );
        my $before = _count('ajax.runs');
        ( $code, $body ) = _req( $app, path => '/app/fwd-seam-ajax',
            query => 'dd_render=1' );
        ok( $code == 403 && $body =~ /read-only no-editor/i
              && _count('ajax.runs') == $before,
            'dd_render forward to ajax: read-only gate stands on the redispatched road' )
          or diag "code=$code count=" . _count('ajax.runs') . " before=$before";
        $before = _count('ajax.runs');
        ( $code, $body ) = _attempt( sub { $port_req->('http://127.0.0.1:9999') } );
        ok( $code == 403 && _count('ajax.runs') == $before,
            '630 wrong port POST ajax: read-only refused either way, nothing runs' )
          or diag "code=$code";
    }
    $config->save_global_web_settings( no_editor => 0 );
}

done_testing();

__END__

=head1 NAME

t/1175-issue546-readonly-gate.t - issue 546 read-only gate pins

=head1 PURPOSE

Pins the read-only no_editor gate over the user-triggered
executing and mutating surfaces named here, not every
surface the product may grow: saved page actions, the
transient action route, legacy token ajax, saved ajax
files, the singleton stop, skill ajax and custom skill
ajax routes, the /skill page routes, WebSocket command
subscriptions, the editor and instruction surfaces in
every mode spelling judged (absent, edit, source, junk,
render), and the core routes again through the real
Dancer entry, under a skill catch-all as well as without
one. A configured surface first proves it executes in
normal mode, with a counter file or a unique answer as
the side effect, and then proves the identical request
under no_editor is refused by name with no new side
effect. Caller-supplied CODE tokens in the AC shapes - root,
legacy ajax, query and body, encoded and re-encoded - are
refused before prepare, execute or save in both modes;
losing, duplicate and beside-token cells judge only that
caller CODE never runs, a safe 400 included. Stored and
template-PERL tokens and malformed-token tidiness are
TODO adjacent follow-ups, not AC gates. HTML-only token
guard and configured saved CODE rendering unchanged. Encoded PATH_INFO spellings, CSRF
fetch metadata and Origin and Referer wiring including
the login and logout backend routes, Host rebinding,
session and machine-key precedence, forwards to the
coded editor, source and singleton stop and an instruction
through a forward, Readiness contention is a TODO adjacent
follow-up. Auth and CSRF ordering is judged in read-only
too: foreign Host 401, no mode sentence to outsiders. Status, rendering and
static reads stay available. The explicit choice itself
is pinned where it can leak or be lost in the shapes
judged: a choice saved outside any project or at HOME
itself, in either direction, the plain value beside the
marker, a project reached through a symlink, the
canonical home appearing beside .d2, and a symlinked
runtime layer in the save lock; and the readiness probe
where a 127.0.0.1 bystander must never answer for a ::1
serve. The issue 479 composition shapes are pinned beside them: the foreground, starting and background child running records carrying this ticket's scope beside the 479 identity, a workers-only change over a live modern listener refused with its record byte-identical, and a dead recorded master over an unproven live listener refused before any marker, cleanup or spawn, a dead record alone still starting clean. The 612 composition roads are judged beside them: dd_play plain and nested action-shaped, dd_render saved, nested edit-shaped, skill and ajax-forward, dd_autosave edit and root, marker-beside and semicolon token spellings, and 630 own-name wrong-port. Named residuals stand in the file header and
beside their cells: saved coded rendering, the menu
helper, machine collectors, the CLI itself, SSL transport,
a live Starman encoded spelling, end-to-end socket
contention, directory writers and explicit overlay
shapes, the A schema spelling, macOS canonicalisation and
Windows inode 0. Unruled safe defaults are flagged beside
their cells as Ryan judgement still owed.

=head1 WHY IT EXISTS

Investigation 537 case 73 found read-only was not
read-only: no_editor blocked the editor, source and save
shapes only, while action POSTs, code-executing ajax and
socket commands still ran, so a user given a read-only
dashboard could execute commands. The ticket scope: user-triggered actions,
ajax, socket commands and skill routes are gated; the operator's own
saved page and nav CODE is unchanged; skill pages by
every spelling and skill nav inside saved rendering
never execute in read-only.

=head1 WHEN TO USE

Run when changing the no_editor gate, web route dispatch,
ajax execution, action routing, skill routes, the
WebSocket subscription gate, or the web record, discovery
and start guards the composition cells judge.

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
not move. A CODE page token at the root is refused by
name in normal mode with the opt-in set, where it
executed before; the HTML-only token still renders.

=cut
