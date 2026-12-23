# Issue 727 pins: an ajax handler named exactly 0.
#
# Mapped on master 8f50df56b74e (657 merged), not done in any
# part that matters: file=0 and /ajax/0 answer 400 missing
# token while the handler stands, a skill-local handler 0
# answers 404, Ajax(file => '0') on a saved page is refused as
# no file at all, and a supplied token=0 is read as no token, so
# beside a file it executes the file where transient tokens
# stand disabled and any other token is forbidden. Nested
# deep/0, 0.pl, ordinary names and page id 0 already work and
# stand as controls, never claimed as this ticket's fix.
#
# Census of falsy seats on the same roads (requirement 6), each
# judged on this master: the file guard and the path carriers
# in Web::App (prefixed, legacy file, skill file), the skill
# ajax path in App and SkillDispatcher, the Zipper Ajax() file
# gate, the token presence and transient-policy seats (ajax
# disabled and allowed, root token, action atoken), and a
# custom runtime route whose target is /ajax/0 are all pinned
# below. Singleton 0 is already length-judged
# (_normalize_saved_ajax_singleton) and pinned as a control.
# type=0 answers the same text/plain an unknown type does, so
# no observable seat stands there. A skill NAMED 0 is out of
# scope with evidence: nav discovery dies on the whole render
# ("Invalid installed skill entry"), a product-wide skill
# identity question, not an ajax filename seat; nothing here
# seeds one. Staged again on the review loop-back: with a skill
# 0 standing, even an ORDINARY skill page dies in nav
# discovery, and the skill road truth-tests the name in the app
# guard, the dispatcher carrier, layers, bookmarks and page
# location alike - no one-guard fix makes it a standing skill,
# so no partial pin pretends otherwise; the record names it a
# follow-up for a scope ruling. A routes.json ajax TARGET of 0
# is this ticket whole and is pinned below. Static file 0 is a different road, not ajax.
# Action id 0: dispatch runs whole beside a working control
# (pinned green below, and t/1191 before it); the render seat
# is NOT proven, because PageDocument::render_html never emits
# the action_urls option at all - the control action URL is
# absent from the same render - so no render pin is claimed.
#
# Outcome only: the real app over a real home, handlers
# testifying by distinct markers and counters that move only
# when a child really runs. Defined-and-length at every site,
# or one honest carrier, all pass if handler 0 behaves exactly
# as any other name and nothing else moves.

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;
use URI::Escape qw(uri_escape);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Codec qw(encode_payload);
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
chdir $home or die "Unable to chdir to $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages    => $store,
    sessions => $sessions,
);
my $ajax   = File::Spec->catdir( $paths->dashboards_root, 'ajax' );
my $counts = File::Spec->catdir( $home, 'counters727' );
make_path( $ajax, $counts );

sub _write {
    my ( $path, $content ) = @_;
    my ( undef, $dir ) = File::Spec->splitpath($path);
    make_path($dir) if defined $dir && $dir ne '';
    open my $fh, '>:raw', $path or die "seed $path: $!";
    print {$fh} $content;
    close $fh or die "seed $path: $!";
    return $path;
}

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

# A handler that can testify only by running: its own marker,
# and a counter outside every served tree.
sub _handler {
    my ( $marker, $counter ) = @_;
    my $path = _counter_path($counter);
    return "open my \$c, '>>', '$path' or die \$!; print \$c qq{ran\\n}; close \$c; print '$marker';";
}

sub _drain {
    my ($body) = @_;
    return $body // '' if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

my $request = sub {
    my (%args) = @_;
    my $response = eval {
        my $r = $app->handle(
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1' },
            %args,
        );
        [ $r->[0], _drain( $r->[2] ) ];
    };
    return $response || [ 0, "died: $@" ];
};

my $request_ct = sub {
    my (%args) = @_;
    my $response = eval {
        my $r = $app->handle(
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1' },
            %args,
        );
        [ $r->[0], $r->[1] // '', _drain( $r->[2] ) ];
    };
    return $response || [ 0, '', "died: $@" ];
};

# Missing handler 0 first, before anything stands: 404 in
# words on both roads, never the missing-token 400.
{
    my $file = $request->( path => '/ajax', query => 'file=0' );
    my $path = $request->( path => '/ajax/0' );
    my $ctl  = $request->( path => '/ajax', query => 'file=absent727' );
    ok( $ctl->[0] == 404 && $ctl->[1] =~ /Ajax handler not found/,
        '727 premise: a missing ordinary handler answers 404 in words, so the missing verdict itself stands on this tree' )
      or diag "control $ctl->[0] $ctl->[1]";
    ok( $file->[0] == 404 && $file->[1] =~ /Ajax handler not found/
          && $path->[0] == 404 && $path->[1] =~ /Ajax handler not found/,
        '727 missing: a missing handler named 0 answers 404 on the file road and the path road alike, never 400 missing token' )
      or diag "file $file->[0] $file->[1]; path $path->[0] $path->[1]";
}

_write( "$ajax/0",               _handler( 'ZERO727',      'zero' ) );
_write( "$ajax/0.pl",            _handler( 'ZEROPL727',    'zeropl' ) );
_write( "$ajax/plain727",        _handler( 'PLAIN727',     'plain' ) );
_write( "$ajax/00",              _handler( 'ZZ727',        'zz' ) );
_write( "$ajax/deep727/0",       _handler( 'NESTED727',  'nestzero' ) );
my $skill_ajax =
  File::Spec->catdir( $paths->skills_root, 'skill727', 'dashboards', 'ajax' );
_write( "$skill_ajax/0",        _handler( 'SKILLZERO727',  'skillzero' ) );
_write( "$skill_ajax/plain727", _handler( 'SKILLPLAIN727', 'skillplain' ) );

ok( -f "$ajax/0" && -f "$skill_ajax/0" && _count('zero') == 0,
    '727 premise: handler 0 stands in the saved tree and the skill tree beside distinct controls, its counter unmoved' );

# Controls first, load-bearing: every near name answers its own
# marker alone, so a zero cell can never green on a neighbour.
for my $case (
    [ '0.pl control',     { path => '/ajax', query => 'file=0.pl' }, 'ZEROPL727' ],
    [ 'ordinary control', { path => '/ajax/plain727' },              'PLAIN727' ],
    [ '00 control',       { path => '/ajax/00' },                    'ZZ727' ],
    [ 'nested 0 control', { path => '/ajax/deep727/0' },            'NESTED727' ],
    [ 'skill control',    { path => '/ajax/skill727/plain727' },    'SKILLPLAIN727' ],
  )
{
    my ( $name, $args, $marker ) = @$case;
    my $r = $request->(%$args);
    ok( $r->[0] == 200 && index( $r->[1], $marker ) >= 0
          && index( $r->[1], 'ZERO727' ) < 0,
        "727 control: the $name answers 200 with its own marker alone, never handler 0" )
      or diag "answered $r->[0] " . substr( $r->[1], 0, 160 );
}

# The ticket whole: both named roads, GET and POST, the child
# really running each time the counter says so.
{
    my $before = _count('zero');
    my $file   = $request->( path => '/ajax', query => 'file=0' );
    my $mid    = _count('zero');
    my $path   = $request->( path => '/ajax/0' );
    ok( $file->[0] == 200 && index( $file->[1], 'ZERO727' ) >= 0 && $mid == $before + 1,
        '727 file road: file=0 reaches the standing handler 0, answers its own marker, and the counter proves the child ran' )
      or diag "answered $file->[0] $file->[1]; counter $before to $mid";
    ok( $path->[0] == 200 && index( $path->[1], 'ZERO727' ) >= 0
          && _count('zero') == $mid + 1,
        '727 path road: /ajax/0 reaches the same handler, its marker and a second real run, never missing token' )
      or diag "answered $path->[0] $path->[1]; counter " . _count('zero');

    my $post = $request->(
        path => '/ajax', method => 'POST', body => 'file=0' );
    ok( $post->[0] == 200 && index( $post->[1], 'ZERO727' ) >= 0,
        '727 file road: a posted file=0 reaches handler 0 too, the body road judged by length as the query is' )
      or diag "answered $post->[0] $post->[1]";

    my $enc = $request->( path => '/ajax', query => 'file=%30' );
    ok( $enc->[0] == 200 && index( $enc->[1], 'ZERO727' ) >= 0,
        '727 file road: an encoded file=%30 decodes to the same seat and runs handler 0, the query spelling never re-hiding it' )
      or diag "answered $enc->[0] $enc->[1]";

    my $typed = $request->( path => '/ajax/0', query => 'type=text&x=727' );
    ok( $typed->[0] == 200 && index( $typed->[1], 'ZERO727' ) >= 0,
        '727 path road: handler 0 beside ordinary parameters still runs, no parameter shape re-hides it' )
      or diag "answered $typed->[0] $typed->[1]";
}

# Skill-local handler 0 and a custom runtime route to /ajax/0:
# the same roads, not example-only closure.
{
    my $r = $request->( path => '/ajax/skill727/0' );
    ok( $r->[0] == 200 && index( $r->[1], 'SKILLZERO727' ) >= 0 && _count('skillzero') == 1,
        '727 skill: a skill-local handler named 0 runs with its own marker, never 404 over a standing file' )
      or diag "answered $r->[0] $r->[1]";

    _write(
        File::Spec->catfile( $paths->config_root, 'routes.json' ),
        '{"/v727/plain":"/ajax/plain727"}'
    );
    my $ctl = $request->( path => '/v727/plain' );
    _write(
        File::Spec->catfile( $paths->config_root, 'routes.json' ),
        '{"/v727/zero":"/ajax/0","/v727/plain":"/ajax/plain727"}'
    );
    my $zero = $request->( path => '/v727/zero' );
    unlink File::Spec->catfile( $paths->config_root, 'routes.json' );
    ok( $ctl->[0] == 200 && index( $ctl->[1], 'PLAIN727' ) >= 0,
        '727 custom premise: a custom runtime route to an ordinary handler answers it, so the route road itself stands' )
      or diag "answered $ctl->[0] " . substr( $ctl->[1], 0, 160 );
    ok( $zero->[0] == 200 && index( $zero->[1], 'ZERO727' ) >= 0,
        '727 custom: a custom runtime route whose target is handler 0 runs it, never dispatched to an empty ajax path' )
      or diag "answered $zero->[0] " . substr( $zero->[1], 0, 160 );
}

# Review loop-back (Q): a skill routes.json entry whose target
# is handler 0. The entry loads (target judged by length in the
# normaliser) and its custom path answers with the declared
# type, but the route-spec lookup behind the ordinary skill
# ajax road still truth-tests the target, so handler 0 alone
# loses its declared default type. The ordinary entry beside
# it keeps its type on both roads.
{
    my $routes = File::Spec->catfile(
        $paths->skills_root, 'skill727', 'config', 'routes.json' );
    _write( $routes,
        '{"ajax":{"0":{"path":"/v727/skillzero","type":"json"},'
          . '"plain727":{"path":"/v727/skillplain","type":"json"}}}' );
    my $ctl    = $request_ct->( path => '/ajax/skill727/plain727' );
    my $custom = $request_ct->( path => '/v727/skillzero' );
    my $zero   = $request_ct->( path => '/ajax/skill727/0' );
    unlink $routes;
    ok( $ctl->[0] == 200 && $ctl->[1] =~ m{\Aapplication/json}
          && index( $ctl->[2], 'SKILLPLAIN727' ) >= 0
          && $custom->[0] == 200 && $custom->[1] =~ m{\Aapplication/json}
          && index( $custom->[2], 'SKILLZERO727' ) >= 0,
        '727 routes target premise: the ordinary typed entry keeps its declared JSON type on the skill ajax road, and the target 0 entry itself loads and answers JSON on its custom path' )
      or diag "control $ctl->[0] $ctl->[1]; custom $custom->[0] $custom->[1]";
    ok( $zero->[0] == 200 && $zero->[1] =~ m{\Aapplication/json}
          && index( $zero->[2], 'SKILLZERO727' ) >= 0,
        '727 routes target: skill handler 0 keeps its declared JSON default type on the ordinary skill ajax road too, the route-spec lookup judged by length never truth' )
      or diag "answered $zero->[0] $zero->[1] " . substr( $zero->[2], 0, 120 );
}

# Empty and absent stay the loud 400; a supplied token=0 is a
# token, forbidden where transient tokens stand disabled, and
# never a quiet road into the file beside it.
{
    my $absent = $request->( path => '/ajax' );
    my $empty  = $request->( path => '/ajax', query => 'file=' );
    ok( $absent->[0] == 400 && $absent->[1] =~ /missing token/
          && $empty->[0] == 400 && $empty->[1] =~ /missing token/,
        '727 empty: absent and empty file values still answer the existing loud 400, length never inventing a handler' )
      or diag "absent $absent->[0]; empty $empty->[0]";

    my $sound = uri_escape( encode_payload(q{print 'TOK727'}) );
    my $ctl   = $request->( path => '/ajax', query => "token=$sound&file=plain727" );
    my $before = _count('plain');
    my $zero   = $request->( path => '/ajax', query => 'token=0&file=plain727' );
    ok( $ctl->[0] == 403 && index( $ctl->[1], 'PLAIN727' ) < 0,
        '727 token premise: a sound token beside a file, transient tokens disabled, is forbidden and the file never runs' )
      or diag "answered $ctl->[0] " . substr( $ctl->[1], 0, 160 );
    ok( $zero->[0] == 403 && index( $zero->[1], 'PLAIN727' ) < 0
          && _count('plain') == $before,
        '727 token: a supplied token=0 is a token, forbidden on the same terms, never read as no token into the file beside it' )
      or diag "answered $zero->[0] " . substr( $zero->[1], 0, 160 );

    # Root and action seats, same policy: a supplied token=0 or
    # atoken=0 disabled is the exact 403 an ordinary token gets,
    # never the home page and never a fall-through death.
    my $root_ctl = $request->( path => '/', query => 'token=junk727' );
    my $root0    = $request->( path => '/', query => 'token=0' );
    ok( $root_ctl->[0] == 403 && $root_ctl->[1] =~ /Transient token URLs are disabled/,
        '727 root premise: an ordinary root token, transient URLs disabled, answers the exact 403 in words' )
      or diag "answered $root_ctl->[0] " . substr( $root_ctl->[1], 0, 160 );
    ok( $root0->[0] == 403 && $root0->[1] eq $root_ctl->[1],
        '727 root: a supplied root token=0 answers that same 403 word for word, never read as no token into the home page' )
      or diag "answered $root0->[0] " . substr( $root0->[1], 0, 160 );

    my $act_ctl = $request->( path => '/action', method => 'POST',
        query => 'atoken=junk727', body => '' );
    my $act0 = $request->( path => '/action', method => 'POST',
        query => 'atoken=0', body => '' );
    ok( $act_ctl->[0] == 403 && $act_ctl->[1] =~ /Transient token URLs are disabled/,
        '727 atoken premise: an ordinary action token, transient URLs disabled, answers the exact 403 in words' )
      or diag "answered $act_ctl->[0] " . substr( $act_ctl->[1], 0, 160 );
    ok( $act0->[0] == 403 && $act0->[1] eq $act_ctl->[1],
        '727 atoken: a supplied atoken=0 answers that same 403 word for word, never a fall-through to a missing page' )
      or diag "answered $act0->[0] " . substr( $act0->[1], 0, 160 );

    # Hostile read: the transient action road also reads its
    # token from the posted body, not only the query. A body
    # token of 0 is a supplied token on the same terms.
    my $body_ctl = $request->( path => '/action', method => 'POST',
        body => 'token=junk727&id=go727' );
    my $body0 = $request->( path => '/action', method => 'POST',
        body => 'token=0&id=go727' );
    my $query0 = $request->( path => '/action', method => 'POST',
        query => 'token=0', body => 'id=go727' );
    ok( $body_ctl->[0] == 403 && $body_ctl->[1] =~ /Transient token URLs are disabled/
          && $query0->[0] == 403 && $query0->[1] eq $body_ctl->[1],
        '727 action body premise: an ordinary posted action token and a query token of 0, transient URLs disabled, answer the exact 403 in words' )
      or diag "body $body_ctl->[0]; query0 $query0->[0] " . substr( $query0->[1], 0, 160 );
    ok( $body0->[0] == 403 && $body0->[1] eq $body_ctl->[1],
        '727 action body: a posted action token of 0 answers that same 403 word for word, never read as no token into an empty transient page' )
      or diag "answered $body0->[0] " . substr( $body0->[1], 0, 160 );

    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $allowed = $request->( path => '/ajax', query => "token=$sound" );
    ok( $allowed->[0] == 200 && index( $allowed->[1], 'TOK727' ) >= 0,
        '727 token control: the sound token road itself still runs where transient URLs stand allowed' )
      or diag "answered $allowed->[0] " . substr( $allowed->[1], 0, 160 );

    # Allowed road: token precedence over the file beside it.
    # Token 0 decodes to empty code on this tree (no invalid-token
    # 400 stands for any token: an ordinary junk token decodes to
    # garbage code and errors in the child), so the honest judge
    # is the empty-code token control beside the same file: the
    # token road answers, the file never runs.
    my $empty_tok = uri_escape( encode_payload('') );
    my $before2   = _count('plain');
    my $ectl = $request->( path => '/ajax', query => "token=$empty_tok&file=plain727" );
    my $mid2 = _count('plain');
    my $zero_allowed = $request->( path => '/ajax', query => 'token=0&file=plain727' );
    ok( index( $ectl->[1], 'PLAIN727' ) < 0 && $mid2 == $before2,
        '727 allowed premise: an empty-code token beside a file takes the token road and the file counter never moves' )
      or diag "answered $ectl->[0] " . substr( $ectl->[1], 0, 160 );
    ok( $zero_allowed->[0] == $ectl->[0] && $zero_allowed->[1] eq $ectl->[1]
          && _count('plain') == $before2,
        '727 allowed: a supplied token=0 beside a file answers exactly as the empty-code token does, token precedence whole, the file never runs' )
      or diag "zero $zero_allowed->[0] " . substr( $zero_allowed->[1], 0, 160 )
      . "; control $ectl->[0] " . substr( $ectl->[1], 0, 160 );
}

# Containment exactly as any other name: traversal refused in
# words, and a symlink named 0 escaping the tree never runs.
{
    # Seeded escape targets, runnable with their own markers and
    # counters, so removing traversal validation whole runs them
    # and reds this cell instead of answering a missing 404.
    _write( File::Spec->catfile( $paths->dashboards_root, '0' ),
        _handler( 'ESCZERO727', 'esczero' ) );
    _write( File::Spec->catfile( $paths->dashboards_root, 'plain727' ),
        _handler( 'ESCPLAIN727', 'escplain' ) );
    my $trav = $request->( path => '/ajax', query => 'file=..%2F0' );
    my $ctl  = $request->( path => '/ajax', query => 'file=..%2Fplain727' );
    unlink File::Spec->catfile( $paths->dashboards_root, '0' ),
      File::Spec->catfile( $paths->dashboards_root, 'plain727' );
    ok( $ctl->[0] == 400 && $ctl->[1] =~ /invalid parent traversal/
          && _count('escplain') == 0,
        '727 containment premise: traversal to a seeded runnable ordinary target answers the exact 400 in words, its counter unmoved' )
      or diag "control $ctl->[0] $ctl->[1]";
    ok( $trav->[0] == 400 && $trav->[1] =~ /invalid parent traversal/
          && index( $trav->[1], 'ESCZERO727' ) < 0 && _count('esczero') == 0,
        '727 containment: parent traversal naming 0 is refused with that same 400 in words, the seeded escape handler never running' )
      or diag "zero $trav->[0] $trav->[1]; counter " . _count('esczero');

  SKIP: {
        my $target = File::Spec->catfile( $paths->dashboards_root, 'escape727.pl' );
        _write( $target, _handler( 'ESCAPE727', 'escape' ) );
        unlink "$ajax/0";
        my $made = eval { symlink( $target, "$ajax/0" ) ? 1 : 0 };
        if ( !$made ) {
            _write( "$ajax/0", _handler( 'ZERO727', 'zero' ) );
            skip 'this machine does not allow the test to create a symlink, the handler 0 containment cell cannot run', 2;
        }
        ok( -l "$ajax/0" && _count('escape') == 0,
            '727 symlink premise: handler 0 is now a symlink to a runnable handler outside the ajax tree, its counter unmoved' );
        my $file = $request->( path => '/ajax', query => 'file=0' );
        my $path = $request->( path => '/ajax/0' );
        ok( $file->[0] == 404 && $path->[0] == 404 && _count('escape') == 0
              && index( $file->[1] . $path->[1], 'ESCAPE727' ) < 0,
            '727 symlink: an escaping symlink named 0 never executes on either road, resolved containment as any other name' )
          or diag "file $file->[0]; path $path->[0]; counter " . _count('escape');
        unlink "$ajax/0";
        _write( "$ajax/0", _handler( 'ZERO727', 'zero' ) );
    }
}

# Creation road: Ajax(file => '0') on a saved page stores the
# handler, emits the stable saved URL, and that URL runs it.
# Page id 0 beside it unchanged (632), singleton 0 length-judged.
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $save = sub {
        my ( $id, $code, $marker ) = @_;
        $store->save_page(
            Developer::Dashboard::PageDocument->from_instruction(
                "TITLE: T727\n$sep\nBOOKMARK: $id\n$sep\nCODE0: $code\n$sep\nHTML: <p>$marker</p>\n"
            ) );
    };
    unlink "$ajax/0";
    $save->( 'mk727',
        "Ajax(jvar => 'window.x727', code => q{print 'MADE727'}, file => '0');",
        'MK727' );
    my $render = $request->( path => '/app/mk727' );
    my ($url) = $render->[1] =~ /set_chain_value\(window,'x727','([^']*)'\)/;
    $url //= '';
    my ( $upath, $uquery ) = split /\?/, $url, 2;
    my $answer = $url eq '' ? [ 0, 'no url' ]
      : $request->( path => $upath, ( defined $uquery ? ( query => $uquery ) : () ) );
    ok( $render->[0] == 200 && $render->[1] !~ /file is required/
          && -f "$ajax/0" && $url =~ m{\A/ajax/0\?}
          && $answer->[0] == 200 && index( $answer->[1], 'MADE727' ) >= 0,
        '727 creation: Ajax naming file 0 on a saved page stores the handler, emits the stable /ajax/0 URL, and that URL runs it, never refused as no file' )
      or diag "render $render->[0]; url [$url]; disk " . ( -f "$ajax/0" ? 1 : 0 )
      . "; followed $answer->[0] " . substr( $answer->[1], 0, 120 );

    $save->( '0', "print '';", 'PAGEZERO727' );
    my $page0 = $request->( path => '/app/0' );
    my $sing  = $request->( path => '/ajax/plain727', query => 'singleton=0' );
    ok( $page0->[0] == 200 && index( $page0->[1], 'PAGEZERO727' ) >= 0
          && $sing->[0] == 200 && index( $sing->[1], 'PLAIN727' ) >= 0,
        '727 controls: page id 0 renders itself and a singleton named 0 runs its handler, both already length-judged and unmoved' )
      or diag "page $page0->[0]; singleton $sing->[0]";
}

# Action id 0 verdict: dispatch proven beside a working
# control; the render seat is not proven and not pinned, since
# render_html emits no action URL for the control either.
{
    require Developer::Dashboard::ActionRunner;
    require Developer::Dashboard::PageResolver;
    _write(
        $paths->config_root . '/config.json',
        '{"providers":[{"id":"act727","page":{"id":"act727","title":"Act",'
          . '"layout":{"body":"act body727"},"state":{"alpha":"zero727"},'
          . '"actions":[{"id":"0","label":"Zero727","kind":"builtin","builtin":"page.state","safe":1},'
          . '{"id":"go727","label":"Go727","kind":"builtin","builtin":"page.state","safe":1}]}}]}'
    );
    my $config  = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $actions = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
    my $act_app = Developer::Dashboard::Web::App->new(
        auth     => $auth,
        config   => $config,
        pages    => $store,
        sessions => $sessions,
        actions  => $actions,
        resolver => Developer::Dashboard::PageResolver->new(
            config => $config, pages => $store, paths => $paths, actions => $actions ),
    );
    my $act = sub {
        my (%args) = @_;
        my $r = eval {
            my $x = $act_app->handle(
                remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' }, %args );
            [ $x->[0], _drain( $x->[2] ) ];
        };
        return $r || [ 0, "died: $@" ];
    };
    my $ctl  = $act->( path => '/app/act727/action/go727', method => 'POST', body => '' );
    my $zero = $act->( path => '/app/act727/action/0',     method => 'POST', body => '' );
    my $render = $act->( path => '/app/act727' );
    ok( $ctl->[0] == 200 && $ctl->[1] =~ /zero727/
          && $zero->[0] == 200 && $zero->[1] =~ /zero727/,
        '727 action: action id 0 dispatches and runs whole beside the working control action, falsy never missing' )
      or diag "control $ctl->[0]; zero $zero->[0] " . substr( $zero->[1], 0, 120 );
    ok( $render->[0] == 200 && index( $render->[1], 'act body727' ) >= 0
          && ( index( $render->[1], '/action/go727' ) < 0
            || index( $render->[1], '/action/0' ) >= 0 ),
        '727 action render verdict: either the render emits no control action URL, so a dropped action 0 URL is not proven, or action 0 stands beside it - a future action-URL feature never reds this ticket alone' )
      or diag "render $render->[0]";
}

done_testing();

__END__

=head1 NAME

t/1260-issue727-ajax-handler-zero.t - ajax handler 0 is reachable

=head1 PURPOSE

Pins issue 727 on master 8f50df56b74e: a standing ajax handler
named exactly 0 runs on the file road and the path road, GET
and POST, as a skill-local handler, through a custom runtime
route, and when a saved page creates it with Ajax file 0; a
missing handler 0 answers 404, empty and absent stay the loud
400, a supplied token=0 is a token under the transient policy,
and traversal and an escaping symlink named 0 are refused
exactly as any other name. Controls 0.pl, 00, nested deep/0,
ordinary and skill names, the sound token road, page id 0 and
singleton 0 stand load-bearing beside every cell. The census
of falsy seats on the same roads, the skill-named-0 exclusion
and the action id 0 verdict (dispatch proven, render not
proven because the control URL is never emitted) stand in the
file header.

=head1 WHY IT EXISTS

Perl truth tests read the string 0 as nothing, so a handler a
user can stand on disk answered missing token, a token nobody
was required to send, and the same shape hid in the skill,
custom-route, creation and token-presence seats. Page id 0 was
settled by issues 612 and 632; this is the ajax filename seat.

=head1 WHEN TO USE

Run it when changing the ajax routes, the saved or skill ajax
path resolution, Zipper Ajax, the transient token policy, or
custom route dispatch.

=head1 HOW TO USE

Run it with prove from the checkout root, built first, as in the
examples. It stands its own temporary home and handlers, and
judges every run by distinct markers and counters, so no
server, browser or network is needed. The symlink cell skips
by name where the machine cannot create one; a skip is never a
pass, and the Windows and macOS legs judge it or name it.

=head1 WHAT USES IT

The issue 727 pair, the pin attack and hostile read on the fix,
and every later proof leg that runs the ordinary test list.

=head1 EXAMPLES

  prove -Iblib/lib -Iblib/arch -Ilib t/1260-issue727-ajax-handler-zero.t
  prove -v -Iblib/lib -Iblib/arch -Ilib t/1260-issue727-ajax-handler-zero.t

=cut
