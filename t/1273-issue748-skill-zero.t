# Issue 748 pins: a skill named exactly 0, supported whole
# (Michael, 20 Dec 2026: road 1, refusal closed).
#
# Replicated on master 7a67221382ba before any pin: ordinary
# skill bookmarks, page, nav, ajax, static, custom routes,
# commands and descendants all answer; the moment a skill 0
# stands beside it the ORDINARY page dies "Invalid installed
# skill entry for nav discovery", /skill/0/bookmarks answers
# 400 Invalid skill name, /ajax/0/plain748 and /ajax/0/0 404,
# static and custom routes 404, config/nav empty, dispatch
# "Missing skill name", and route 0 in an ordinary skill
# answers 400 Invalid skill route. A child under skill 0
# already answers (the joined name is truthy), so that road
# stands as a control, never claimed as the fix.
#
# Census, every falsy skill-identity seat found by grep over
# lib/, each pinned below by the road that reaches it or named
# already length-judged: Web::App skill guard and route guard,
# custom-route skill_name, static path; SkillDispatcher
# dispatch, exec_command, hooks both roads, config, fragment,
# path, command path/spec/hooks, route_response carrier, nav
# pages and layers form, nav discovery entry, page load,
# layers, command spec, page location (name and route id),
# routes-for, static roots/path, bookmark entries, nav route
# ids, descendants; SkillManager path, enabled, usage, update,
# enable, disable, uninstall and its ddfile unregister, install
# repo name and gitignore register; CLI skills argv for usage,
# disable, enable, uninstall and _exec; Zipper and PageRuntime
# Ajax context skill_name (custom and plain URL in one page).
# Already defined-and-length, judged by the roads above and
# not re-pinned as faults: PathRegistry, SkillManager safe
# name, Config, DockerCompose, EnvLoader, CLI Complete and
# Which, ajax file paths, route-spec lookups (727). Command
# named 0 and static FILE named 0 are different identities:
# filename 0 is ticket 750, ruled separately, not absorbed; here the
# static filename is ordinary. Empty and absent keep loud
# refusals. Traversal stays refused; 661 unchanged.
#
# Outcome only: the real app and dispatcher over a real home,
# distinct markers per skill so no cell greens on a neighbour.

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Capture::Tiny qw(capture);
use Developer::Dashboard::Auth;
use Developer::Dashboard::CLI::Suggest;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::SkillDispatcher;
use Developer::Dashboard::SkillManager;
use Developer::Dashboard::Web::App;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{$_}
  for qw(DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS DEVELOPER_DASHBOARD_SSL_PROXIED
  DEVELOPER_DASHBOARD_BOOKMARKS DEVELOPER_DASHBOARD_RUNTIME_LAYERS);
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store = Developer::Dashboard::PageStore->new( paths => $paths );
my $app   = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages    => $store,
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
my $dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $paths );
my $manager    = Developer::Dashboard::SkillManager->new( paths => $paths );

sub _write {
    my ( $path, $content, $mode ) = @_;
    make_path( ( File::Spec->splitpath($path) )[1] );
    open my $fh, '>:raw', $path or die "seed $path: $!";
    print {$fh} $content;
    close $fh or die "seed $path: $!";
    chmod $mode, $path if defined $mode;
    return $path;
}

my $divider = ':' . ( '-' x 80 ) . ':';

sub _page {
    my ( $title, $body, $code ) = @_;
    return "TITLE: $title\n$divider\nBOOKMARK: $title\n$divider\nHTML:\n$body\n"
      . ( defined $code ? "$divider\nCODE1: $code\n" : '' );
}

sub _skill {
    my ( $root, $tag, %args ) = @_;
    _write( "$root/config/config.json",
        qq|{"marker748":"$tag","skill_name":"$args{name}"}\n| );
    _write( "$root/dashboards/welcome", _page( "welcome$tag", "WELCOME$tag" ) );
    _write( "$root/dashboards/index",   _page( "index$tag",   "INDEX$tag" ) );
    _write( "$root/dashboards/0",       _page( "zero$tag",    "ROUTEZERO$tag" ) );
    _write( "$root/dashboards/nav/$tag.tt", "<div>NAV$tag</div>\n" );
    _write( "$root/dashboards/ajax/plain748", "print '[AJAX$tag]';" );
    _write( "$root/dashboards/ajax/other748", "print '[OTHER$tag]';" );
    _write( "$root/dashboards/ajax/0",        "print '[AJAXZERO$tag]';" );
    _write( "$root/dashboards/public/js/info748.js",     "STATIC$tag\n" );
    _write( "$root/dashboards/public/others/info748.txt", "OTHERS$tag\n" );
    _write( "$root/cli/hello748", "#!/usr/bin/env perl\nprint 'CLI$tag';\n", 0755 );
    _write( "$root/cli/__init__", "#!/usr/bin/env perl\nprint '[INIT$tag]';\n", 0755 );
    _write( "$root/cli/hello748.d/10-hook",
        "#!/usr/bin/env perl\nprint 'HOOK$tag';\n", 0755 );
    _write( "$root/config/routes.json", $args{routes} ) if $args{routes};
    if ( $args{ajaxpage} ) {
        _write(
            "$root/dashboards/ajaxpage",
            _page(
                "ajaxpage$tag",
                "<script>var endpoints={};</script> AJAXPAGE$tag",
                "Ajax jvar => 'endpoints.x', file => 'plain748', type => 'text';"
                  . " Ajax jvar => 'endpoints.y', file => 'other748', type => 'text';"
            )
        );
    }
    return $root;
}

sub _drain {
    my ($body) = @_;
    return $body // '' if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

sub _request {
    my ( $path, %args ) = @_;
    my $response = eval {
        my $r = $app->handle(
            path => $path, remote_addr => '127.0.0.1',
            headers => { host => '127.0.0.1' }, %args );
        [ $r->[0], _drain( $r->[2] ) ];
    };
    return $response || [ 0, "died: $@" ];
}

sub _has { my ( $r, $marker ) = @_; return $r->[0] == 200 && index( $r->[1], $marker ) >= 0 }
sub _diag { my ($r) = @_; my $b = $r->[1]; $b =~ s/\s+/ /g; return "answered $r->[0] " . substr( $b, 0, 220 ) }

my $plain = File::Spec->catdir( $paths->skills_root, 'plain748' );
_skill( $plain, 'PLAIN', name => 'plain748', ajaxpage => 1,
    routes => '{"/c748/plain":"/app/welcome","/c748/plainajax":"/ajax/plain748","/c748/plainstatic":"/js/info748.js"}' );
_skill( "$plain/skills/child748", 'PCHILD', name => 'child748' );
$store->save_page( Developer::Dashboard::PageDocument->new(
    id => '0', title => 'PageZero748', layout => { body => 'PAGEZERO748' } ) );
_write( File::Spec->catfile( $paths->dashboards_root, 'ajax', '0' ),
    "print '[SAVEDAJAXZERO748]';" );

# Controls whole, before skill 0 stands: every road this ticket
# demands for 0 already answers for an ordinary skill, so a red
# below is identity, never staging.
{
    my @roads = (
        [ '/skill/plain748/bookmarks',          '"skill":"plain748"' ],
        [ '/skill/plain748/bookmarks/welcome',  'WELCOMEPLAIN' ],
        [ '/skill/plain748/welcome',            'WELCOMEPLAIN' ],
        [ '/ajax/plain748/plain748',            '[AJAXPLAIN]' ],
        [ '/ajax/plain748/0',                   '[AJAXZEROPLAIN]' ],
        [ '/js/plain748/info748.js',            'STATICPLAIN' ],
        [ '/others/plain748/info748.txt',       'OTHERSPLAIN' ],
        [ '/c748/plain',                        'WELCOMEPLAIN' ],
        [ '/c748/plainajax',                    '[AJAXPLAIN]' ],
        [ '/c748/plainstatic',                  'STATICPLAIN' ],
        [ '/ajax/plain748/child748/plain748',   '[AJAXPCHILD]' ],
        [ '/app/0',                             'PAGEZERO748' ],
        [ '/ajax/0',                            '[SAVEDAJAXZERO748]' ],
    );
    my @bad = grep { !_has( _request( $_->[0] ), $_->[1] ) } @roads;
    my $page = _request('/skill/plain748/bookmarks/welcome');
    my $ajaxpage = _request('/skill/plain748/bookmarks/ajaxpage');
    my $dispatch = $dispatcher->dispatch( 'plain748', 'hello748' );
    ok( !@bad
          && index( $page->[1], 'NAVPLAIN' ) >= 0
          && index( $page->[1], 'NAVPCHILD' ) >= 0
          && index( $ajaxpage->[1], '/c748/plainajax' ) >= 0
          && index( $ajaxpage->[1], '/ajax/plain748/other748' ) >= 0
          && ( $dispatch->{stdout} // '' ) eq 'HOOKPLAINCLIPLAIN'
          && $dispatcher->get_skill_config('plain748')->{marker748} eq 'PLAIN',
        '748 premise: every ordinary road answers whole before skill 0 stands - bookmarks, page and nav, ajax incl handler 0, static, custom, descendant, page id 0, saved handler 0, Ajax CODE urls, command with hook, config' )
      or diag "bad: " . join( ',', map { $_->[0] } @bad )
      . "; ajaxpage " . _diag($ajaxpage)
      . "; dispatch " . ( $dispatch->{stdout} // $dispatch->{error} // '?' );
}

my $zero = File::Spec->catdir( $paths->skills_root, '0' );
_skill( $zero, 'ZERO', name => '0', ajaxpage => 1,
    routes => '{"/c748/zero":"/app/welcome","/c748/zeroajax":"/ajax/plain748","/c748/zerostatic":"/js/info748.js"}' );
_skill( "$zero/skills/child748",  'ZCHILD', name => 'child748' );
_skill( "$plain/skills/0",        'PZERO',  name => '0' );

ok( grep( { $_->{skill_name} eq '0' } $paths->installed_skill_entries ),
    '748 premise: installed_skill_entries lists skill 0 from disk, so discovery itself never refused the name' );

# The deciding requirement.
{
    my $r = _request('/skill/plain748/bookmarks/welcome');
    ok( _has( $r, 'WELCOMEPLAIN' )
          && index( $r->[1], 'NAVPLAIN' ) >= 0
          && index( $r->[1], 'NAVZERO' ) >= 0
          && index( $r->[1], 'NAVZCHILD' ) >= 0
          && index( $r->[1], 'NAVPZERO' ) >= 0,
        '748 deciding: an ordinary skill page renders 200 with skill 0 standing beside it, and the nav carries skill 0, its child and the nested 0 - never a die, never silently dropped' )
      or diag _diag($r);
    my $saved = _request('/app/0');
    ok( _has( $saved, 'PAGEZERO748' ),
        '748 deciding: a saved page renders too with skill 0 standing, page id 0 unchanged' )
      or diag _diag($saved);
}

{
    my $r = _request('/skill/0/bookmarks');
    ok( $r->[0] == 200 && index( $r->[1], '"skill":"0"' ) >= 0
          && index( $r->[1], '"welcome"' ) >= 0 && index( $r->[1], '"0"' ) >= 0,
        '748 bookmarks: /skill/0/bookmarks answers its own JSON, skill 0 by name and its entries whole' )
      or diag _diag($r);
    for my $case (
        [ '/skill/0/bookmarks/welcome', 'WELCOMEZERO', 'bookmark page' ],
        [ '/skill/0/welcome',           'WELCOMEZERO', 'page route' ],
        [ '/skill/0/index',             'INDEXZERO',   'index page' ],
        [ '/skill/0/0',                 'ROUTEZEROZERO', 'route 0 in skill 0' ],
        [ '/skill/plain748/0',          'ROUTEZEROPLAIN', 'route 0 in an ordinary skill' ],
        [ '/skill/plain748/bookmarks/0','ROUTEZEROPLAIN', 'bookmark 0 in an ordinary skill' ],
      )
    {
        my $got = _request( $case->[0] );
        ok( _has( $got, $case->[1] ) && index( $got->[1], 'WELCOMEPLAIN' ) < 0,
            "748 page: the $case->[2] renders its own marker alone" )
          or diag _diag($got);
    }
}

{
    for my $case (
        [ '/ajax/0/plain748',        '[AJAXZERO]',     'skill 0 ordinary handler' ],
        [ '/ajax/0/0',               '[AJAXZEROZERO]', 'skill 0 handler 0' ],
        [ '/js/0/info748.js',        'STATICZERO',   'skill 0 js static, ordinary filename' ],
        [ '/others/0/info748.txt',   'OTHERSZERO',   'skill 0 others static' ],
        [ '/c748/zero',              'WELCOMEZERO',  'skill 0 custom app route' ],
        [ '/c748/zeroajax',          '[AJAXZERO]',     'skill 0 custom ajax route' ],
        [ '/c748/zerostatic',        'STATICZERO',   'skill 0 custom static route' ],
        [ '/ajax/0/child748/plain748', '[AJAXZCHILD]', 'child under skill 0 ajax' ],
        [ '/js/0/child748/info748.js', 'STATICZCHILD','child under skill 0 static' ],
        [ '/ajax/plain748/0/plain748', '[AJAXPZERO]',  'nested skill 0 ajax' ],
        [ '/js/plain748/0/info748.js', 'STATICPZERO','nested skill 0 static' ],
      )
    {
        my $got = _request( $case->[0] );
        ok( _has( $got, $case->[1] ),
            "748 road: $case->[2] answers 200 with its own marker" )
          or diag _diag($got);
    }
    my $post = _request( '/ajax/0/plain748', method => 'POST', body => 'x=1' );
    ok( _has( $post, '[AJAXZERO]' ),
        '748 ajax: a posted skill 0 handler runs on the same terms as the GET' )
      or diag _diag($post);
    my $ajaxpage = _request('/skill/0/bookmarks/ajaxpage');
    ok( _has( $ajaxpage, 'AJAXPAGEZERO' )
          && index( $ajaxpage->[1], '/c748/zeroajax' ) >= 0
          && index( $ajaxpage->[1], '/ajax/0/other748' ) >= 0,
        '748 Ajax CODE: a skill 0 page mints its custom ajax url and its plain /ajax/0 url, the context name never read as no skill' )
      or diag _diag($ajaxpage);
    my $trav = _request('/js/0/../plain748/info748.js');
    ok( $trav->[0] != 200 && index( $trav->[1], 'STATICPLAIN' ) < 0,
        '748 containment: traversal out of skill 0 stays refused, no neighbour asset' )
      or diag _diag($trav);
}

# Dispatcher and manager seats the web roads do not all reach.
{
    my $nav = eval { $dispatcher->skill_nav_pages('0') } || [];
    my $all = eval { $dispatcher->all_skill_nav_pages } || [];
    my %ids = map { $_->{id} => 1 } @{$all};
    ok( @{$nav} == 1 && $nav->[0]{id} eq '0/nav/ZERO.tt'
          && $ids{'0/nav/ZERO.tt'} && $ids{'0/child748/nav/ZCHILD.tt'}
          && $ids{'plain748/0/nav/PZERO.tt'} && $ids{'plain748/nav/PLAIN.tt'},
        '748 nav API: skill 0 nav pages stand by exact id and all-skill discovery carries every descendant' )
      or diag "nav=@{[map {$_->{id}} @{$nav}]} all=@{[sort keys %ids]}";
    ok( ( $dispatcher->get_skill_config('0')->{marker748} // '' ) eq 'ZERO'
          && ( $dispatcher->config_fragment('0')->{'_0'}{marker748} // '' ) eq 'ZERO'
          && ( $dispatcher->get_skill_path('0') // '' ) eq $zero
          && ( $dispatcher->command_path( '0', 'hello748' ) // '' ) =~ /hello748\z/
          && $dispatcher->command_spec( '0', 'hello748' )
          && $dispatcher->command_hook_paths( '0', 'hello748' ) == 1,
        '748 dispatcher: config, fragment under _0, path, command path, spec and hooks all resolve skill 0' );
    my $dispatch = $dispatcher->dispatch( '0', 'hello748' );
    my $hooks    = $dispatcher->execute_hooks( '0', 'hello748' );
    ok( ( $dispatch->{stdout} // '' ) eq 'HOOKZEROCLIZERO'
          && ( $dispatch->{exit_code} // -1 ) == 0
          && $hooks->{hooks}{'10-hook'}{stdout} eq 'HOOKZERO',
        '748 command: skill 0 command runs with its hook, exact output, never Missing skill name' )
      or diag "dispatch=" . ( $dispatch->{stdout} // $dispatch->{error} // '?' );
    ok( ( $manager->get_skill_path('0') // '' ) eq $zero
          && $manager->is_enabled('0')
          && !$manager->usage('0')->{error}
          && grep( { ( $_->{repo_name} // $_->{name} // '' ) eq '0' } @{ $manager->list } ),
        '748 manager: path, enabled, usage and list all carry skill 0 by name' )
      or diag "usage=" . ( $manager->usage('0')->{error} // 'ok' );
    my $ctl = $manager->update('plain748');
    my $upd = $manager->update('0');
    ok( $ctl->{error} && $ctl->{error} !~ /Missing/
          && $upd->{error} && $upd->{error} !~ /Missing|not found/,
        '748 update: a non-git skill 0 fails as a non-git ordinary skill does, never Missing or not found' )
      or diag "control=$ctl->{error}; zero=" . ( $upd->{error} // 'success' );
}

# exec_command replaces its process, so it is judged in a child
# on both skills; the CLI _exec argv seat rides the same child.
{
    my $script = _write( "$home/exec748.pl", <<'CHILD' );
use strict; use warnings;
use FindBin qw($Bin);
my ( $lib, $mode, $skill ) = @ARGV;
unshift @INC, $lib;
if ( $mode eq 'cli' ) {
    require Developer::Dashboard::CLI::Skills;
    exit Developer::Dashboard::CLI::Skills::run_skills_command(
        command => 'skills', args => [ '_exec', $skill, 'hello748' ] );
}
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::SkillDispatcher;
my $d = Developer::Dashboard::SkillDispatcher->new(
    paths => Developer::Dashboard::PathRegistry->new( home => $ENV{HOME} ) );
my $r = $d->exec_command( $skill, 'hello748' );
print 'ERROR:', $r->{error} // 'returned';
exit 3;
CHILD
    my $run = sub {
        my ( $mode, $skill ) = @_;
        my $out = qx{"$^X" "$script" "$Bin/../lib" $mode $skill 2>&1};
        return ( $? >> 8, $out // '' );
    };
    my ( $ctl_rc, $ctl ) = $run->( 'api', 'plain748' );
    my ( $rc, $out ) = $run->( 'api', '0' );
    my ( $cli_rc, $cli ) = $run->( 'cli', '0' );
    ok( $ctl_rc == 0 && index( $ctl, 'CLIPLAIN' ) >= 0,
        '748 exec premise: an ordinary skill command execs in a child with its marker' )
      or diag "rc=$ctl_rc $ctl";
    ok( $rc == 0 && index( $out, 'CLIZERO' ) >= 0
          && $cli_rc == 0 && index( $cli, 'CLIZERO' ) >= 0,
        '748 exec: skill 0 execs through the dispatcher and through the CLI _exec argv alike, streaming hooks included' )
      or diag "api rc=$rc $out; cli rc=$cli_rc $cli";
}

# Bare init through the real bin/d2: argv 0 must survive the
# shift and the bare-init truth test both, and the dotted
# switchboard resolves skill 0 too. Ordinary control first.
{
    my $d2 = "$Bin/../bin/d2";
    my $run = sub {
        my (@args) = @_;
        my $out = qx{"$^X" "$d2" @args 2>&1};
        return ( $? >> 8, $out // '' );
    };
    my ( $crc, $ctl ) = $run->('plain748');
    ok( $crc == 0 && index( $ctl, '[INITPLAIN]' ) >= 0,
        '748 bare premise: d2 plain748 runs its cli/__init__ through the real switchboard' )
      or diag "rc=$crc $ctl";
    my ( $rc, $out ) = $run->('0');
    my ( $drc, $dotted ) = $run->('0.hello748');
    ok( $rc == 0 && index( $out, '[INITZERO]' ) >= 0,
        '748 bare: d2 0 runs skill 0 cli/__init__, argv and bare-init seats both length-judged, never usage' )
      or diag "rc=$rc $out";
    ok( $drc == 0 && index( $dotted, 'CLIZERO' ) >= 0,
        '748 dotted: d2 0.hello748 resolves skill 0 through the switchboard' )
      or diag "rc=$drc $dotted";
}

# Empty and absent keep the loud refusals, exact.
{
    my $empty_name  = $app->skill_route_response( skill_name => '', route => 'welcome' );
    my $empty_route = $app->skill_route_response( skill_name => 'plain748', route => '' );
    my $absent      = $app->skill_route_response( skill_name => 'plain748' );
    ok( $empty_name->[0] == 400 && $empty_name->[2] eq "Invalid skill name\n"
          && $empty_route->[0] == 400 && $empty_route->[2] eq "Invalid skill route\n"
          && $absent->[0] == 400 && $absent->[2] eq "Invalid skill route\n"
          && $dispatcher->dispatch( '', 'hello748' )->{error} eq 'Missing skill name'
          && $manager->usage('')->{error} eq 'Missing repo name'
          && !$manager->is_enabled(''),
        '748 empty: empty and absent names and routes keep their exact loud refusals, length never inventing a skill' );
    my $missing = _request('/skill/absent748/bookmarks');
    ok( $missing->[0] == 404,
        '748 missing: an absent ordinary skill still answers 404 beside skill 0' )
      or diag _diag($missing);
}

# Suggest, fixed beyond the original pins and pinned here in
# the hostile read so it cannot regress silently: skill 0
# commands are its own alone, never the all-skills list a
# falsy name used to answer.
{
    my $suggest = Developer::Dashboard::CLI::Suggest->new( paths => $paths, manager => $manager );
    my @own = $suggest->skill_commands('0');
    my %own = map { $_ => 1 } @own;
    ok( $own{'0'} && $own{'0.hello748'}
          && !( grep { /plain748/ } @own ),
        '748 suggest: skill 0 commands are its own exact list, no neighbour, never the all-skills fallthrough' )
      or diag "suggest 0: @own";
}

# CLI argv and manager lifecycle, last because it moves state:
# usage, disable, enable, uninstall with its ddfile entry, then
# a local install whose repo name is 0.
{
    require Developer::Dashboard::CLI::Skills;
    my $cli = sub {
        my (@args) = @_;
        # fd capture, never a scalar STDOUT: building paths on
        # Windows secures directories through Platform::_capture,
        # whose fd save/restore destroys a localized scalar handle
        # (proven: child noise leaks, later prints lost - proof
        # 1503 cell 39). Capture::Tiny is t/92's standing shape.
        my ( $rc, $err );
        my ( $out, undef, $ok ) = capture {
            $rc = eval {
                Developer::Dashboard::CLI::Skills::run_skills_command(
                    command => 'skills', args => \@args );
            };
            $err = $@ // '';
            return defined $rc ? 1 : 0;
        };
        return ( defined $rc ? $rc : -1, $out // '', $ok ? '' : ( $err // 'died' ) );
    };
    my ( $rc, $out, $err ) = $cli->( 'usage', '0', '-o', 'json' );
    ok( $rc == 0 && $out =~ /"name"\s*:\s*"0"/ && $err eq '',
        '748 CLI: d2 skills usage 0 answers, the argv name never read as no argument' )
      or diag "rc=$rc out=$out err=$err";
    my ( $drc, undef, $derr ) = $cli->( 'disable', '0', '-o', 'json' );
    my $disabled = $manager->is_enabled('0') ? 0 : 1;
    my ( $erc, undef, $eerr ) = $cli->( 'enable', '0', '-o', 'json' );
    ok( $drc == 0 && $disabled && $erc == 0 && $manager->is_enabled('0'),
        '748 CLI: skill 0 disables and re-enables through the argv road, state real each way' )
      or diag "disable rc=$drc $derr; enable rc=$erc $eerr";

    my $ddfile = File::Spec->catfile( $paths->home_runtime_root, 'ddfile' );
    _write( $ddfile, "owner/0\nowner/plain748\n" );
    my ( $urc, $uout, $uerr ) = $cli->( 'uninstall', '0', '-o', 'json' );
    my $left = do { open my $fh, '<', $ddfile or die $!; local $/; <$fh> } // '';
    ok( $urc == 0 && !-d $zero && index( $left, 'owner/plain748' ) >= 0
          && index( $left, "owner/0\n" ) < 0,
        '748 uninstall: skill 0 uninstalls through the CLI, tree gone and its ddfile entry alone removed' )
      or diag "rc=$urc out=$uout err=$uerr ddfile=$left";

    my $source = "$home/sources748/0";
    _skill( $source, 'REBORN', name => '0' );
    make_path("$source/.git");
    _write( "$source/.env", "VERSION=1.0\n" );
    _write( File::Spec->catfile( $paths->home_runtime_root, '.gitignore' ), "keep\n" );
    my $ctl_source = "$home/sources748/install748";
    _skill( $ctl_source, 'INSTALLED', name => 'install748' );
    make_path("$ctl_source/.git");
    _write( "$ctl_source/.env", "VERSION=1.0\n" );
    my $ctl = $manager->install($ctl_source);
    my $got = $manager->install($source);
    my $ignore = do {
        open my $fh, '<', File::Spec->catfile( $paths->home_runtime_root, '.gitignore' )
          or die $!;
        local $/; <$fh>;
    } // '';
    ok( $ctl->{success} && $ctl->{repo_name} eq 'install748',
        '748 install premise: an ordinary local skill installs by name' )
      or diag "control=" . ( $ctl->{error} // '?' );
    ok( $got->{success} && $got->{repo_name} eq '0' && -d $zero
          && index( $ignore, 'skills/0/' ) >= 0
          && ( $dispatcher->get_skill_config('0')->{marker748} // '' ) eq 'REBORN',
        '748 install: a local skill named 0 installs whole, gitignore registered, config readable' )
      or diag "got=" . ( $got->{error} // $got->{repo_name} // '?' ) . " ignore=$ignore";
}

done_testing();

__END__

=head1 NAME

t/1273-issue748-skill-zero.t - a skill named exactly 0, supported whole

=head1 SYNOPSIS

  prove -Iblib/lib -Iblib/arch -Ilib t/1273-issue748-skill-zero.t

=head1 PURPOSE

Pins issue 748, road 1: an ordinary skill renders with skill 0
standing beside it, and skill 0 works whole - nav, bookmarks,
pages, route 0, ajax including handler 0, static with an
ordinary filename, custom routes, Ajax CODE urls, descendants,
commands, manager and CLI lifecycle. Empty and absent keep
loud refusals. The seat census stands in the file header;
static filename 0 is ticket 750 and is not absorbed.

=head1 WHY IT EXISTS

Perl truth tests read the name 0 as nothing, so nav discovery
died on every ordinary render and no road could reach the
skill. One guard fixed alone would green a skill that still
kills renders, so every road is pinned.

=head1 WHEN TO USE

Run it when changing skill identity, discovery, routing,
dispatch, manager lifecycle or the skills CLI.

=head1 HOW TO USE

Run it with prove from the checkout root, built first. It stands
its own temporary home and skills; no server or network needed.
Windows and macOS are judged by their proof legs, never claimed
from Linux.

=head1 WHAT USES IT

The issue 748 pair, the pin attack and hostile read, and every
later proof leg that runs the ordinary test list.

=head1 EXAMPLES

  prove -Iblib/lib -Iblib/arch -Ilib t/1273-issue748-skill-zero.t
  prove -v -Iblib/lib -Iblib/arch -Ilib t/1273-issue748-skill-zero.t

=cut
