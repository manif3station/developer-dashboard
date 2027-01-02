#!/usr/bin/env perl

use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir tempfile);
use JSON::XS ();
use Test::More;

# t/1306-issue866-custom-routes-psgi.t
#
# Issue 866 (588 group 6): custom routes and app.psgi defects, pinned
# from Marta's investigation at master c337db07
# (~/workspace/d2/marta/records/866-investigation.md). Every named
# defect still reproduces on master; these pins are its TDD branch.
#
# D1 - built-in patterns shadow custom paths: a custom route declared
#      for a path a built-in pattern answers (here /system/status) is
#      never consulted; the built-in response stands.
# D2 - a built-in handler's result, 404 included, never falls through
#      to a custom route declared for the same path
#      (/js/ghost866.js, /app/ghost866, and - added on Faye's pin
#      attack fault F3 - /css/ghost866.css, /ajax/ghost866 and
#      /skill/ghost866/run).
# D3 - runtime re-dispatch escapes kind: inside one runtime layer the
#      reversed whole list lets a later kind beat an earlier kind, so
#      /kind866 declared under both app and others resolves to others,
#      against the app-first kind order that binds skills.
# D4 - runtime duplicates never die: the same runtime path declared
#      in two layers, and the same runtime target declared in two
#      layers, are accepted silently; skill paths and single-flat-file
#      targets die on the same shapes. Re-shaped under issue 897:
#      the target death is scoped to duplicate PATH claims, so the
#      D4 target cells judge same-path duplication, and a shared
#      target across distinct paths is a legitimate alias. A path
#      claim arriving through a typed entry aliases list counts as
#      a claim too (Faye pin attack F1 on the 897 pins): a
#      canonical-only claims loop must not let a cross-layer
#      duplication through an aliases list resolve. An alias
#      claim counts against another alias claim as well (Faye
#      delta re-attack R2 on 24bbe13be): the same path in the
#      aliases lists of typed entries in two layers must die on
#      it, not resolve silently to a winner. A duplication split
#      across three layers dies as well (Faye round-three
#      re-attack R3 on d09500f80): a claims loop counting only
#      the first two files must not let a claim whose second
#      sits in the third layer resolve silently. The depth
#      ladder has no top, so the depth cells are generated
#      instead (Faye round-four re-attack R4 on 80c1e9401):
#      the second claim is placed at each depth from 2 to 8
#      with generated unrelated layers between, and a claims
#      loop bounded at any depth inside the sweep must red.
# F1 - Gitar finding 1 on PR 891, under Ryan's ruling: the runtime
#      duplicate death is scoped to the duplicated path's own
#      resolution - unaffected roads, built-in and custom alike,
#      answer while a duplicate stands elsewhere, and the death
#      fires only for the duplicated path itself. Staged below the
#      D4 sections, through a full dispatch on two real config
#      layers; red at the implementation head ea8c678e for exactly
#      the unaffected-roads cells.
# D5 - app.psgi builds Web::App without the config service or the
#      indicator store and Web::Server without paths, workers, SSL or
#      subject alternative names, on a path registry whose roots are
#      the hardcoded $HOME/projects|src|work trio: the machine API is
#      dead, no-editor and no-indicators are ignored, status cannot
#      sync collectors, skill lib/Dashboard.pm routes can never load,
#      there is no SSL redirect, and configured workspace roots are
#      invisible. D5 is judged in a child process that loads the real
#      app.psgi with staged operator config and reads back the objects
#      app.psgi actually built.
#
# Every pin stages its premise as its own assertion first; a pin that
# cannot stage its premise does not get to judge the defect.

my $repo = File::Spec->rel2abs('.');

sub write_file {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $text;
    close $fh or die "close $path: $!";
    return $path;
}

# --------------------------------------------------------------------
# In-process staging (D1 and D2): one runtime config layer declaring
# custom routes, one staged machine API key, staged web flags.
# --------------------------------------------------------------------

my $base = tempdir( 'dd-866-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
my $home = File::Spec->catdir( $base, 'home' );
my $cfg  = File::Spec->catdir( $base, 'configs' );
make_path( $home, $cfg );

write_file( File::Spec->catfile( $cfg, 'routes.json' ), <<'EOF' );
{
   "/system/status" : "/app/welcome866",
   "/app/ghost866"  : "/app/welcome867",
   "/plain866"      : "/app/welcome868",
   "/js/ghost866.js" : "/js/websocket.js",
   "/css/ghost866.css" : "/js/jquery.js",
   "/ajax/ghost866" : "/app/welcome870",
   "/skill/ghost866/run" : "/app/welcome869"
}
EOF

write_file( File::Spec->catfile( $cfg, 'api.json' ),
    JSON::XS->new->encode( { 'probe-client' => { secret => 'probe-secret', ajax => ['/ajax/status'] } } ) . "\n" );
write_file( File::Spec->catfile( $cfg, 'config.json' ),
    JSON::XS->new->encode( { web => { no_editor => 0, no_indicators => 0 } } ) . "\n" );

local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_CONFIGS} = $cfg;

require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::Config;
require Developer::Dashboard::PageStore;
require Developer::Dashboard::IndicatorStore;
require Developer::Dashboard::PageRuntime;
require Developer::Dashboard::Auth;
require Developer::Dashboard::ActionRunner;
require Developer::Dashboard::PageResolver;
require Developer::Dashboard::Prompt;
require Developer::Dashboard::SessionStore;
require Developer::Dashboard::Web::App;
require Developer::Dashboard::SkillDispatcher;

my $paths = Developer::Dashboard::PathRegistry->new(
    workspace_roots => [],
    project_roots   => [],
);
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $pages  = Developer::Dashboard::PageStore->new( paths => $paths );
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runtime = Developer::Dashboard::PageRuntime->new(
    files => $files, paths => $paths, aliases => $config->path_aliases );
my $auth = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $actions = Developer::Dashboard::ActionRunner->new( files => $files, paths => $paths );
my $resolver = Developer::Dashboard::PageResolver->new(
    actions => $actions, config => $config, pages => $pages, paths => $paths );
my $prompt = Developer::Dashboard::Prompt->new( paths => $paths, indicators => $indicators );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );

my $app = Developer::Dashboard::Web::App->new(
    actions  => $actions,
    auth     => $auth,
    config   => $config,
    pages    => $pages,
    prompt   => $prompt,
    resolver => $resolver,
    runtime  => $runtime,
    sessions => $sessions,
);
my $dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $paths );

sub dispatch_get {
    my ($path) = @_;
    my $res = eval {
        $app->dispatch_request(
            path        => $path,
            method      => 'GET',
            query       => '',
            body        => '',
            headers     => { host => '127.0.0.1' },
            remote_addr => '127.0.0.1',
        );
    };
    return ( 'DIED', '', $@ ) if $@;
    return @{ $res || [] };
}

# Premises for D1 and D2: the staged config is live and every custom
# route below resolves to its declared spec before any dispatch is
# judged.
is( scalar( keys %{ $config->api_keys } ), 1,
    'premise: staged config service reads the one staged API key' );
is( $config->web_settings->{no_indicators}, 0,
    'premise: staged config service reads the staged web settings' );
for my $p ( '/system/status', '/app/ghost866', '/plain866', '/js/ghost866.js', '/css/ghost866.css', '/ajax/ghost866', '/skill/ghost866/run' ) {
    my $spec = $dispatcher->resolve_custom_route_path($p);
    ok( $spec, "premise: custom route spec resolves for $p" );
}

# --- D1: patterns shadow custom paths -------------------------------
{
    my ( $code, $type, $body ) = dispatch_get('/plain866');
    is( $code, 200, 'guard: custom path under no pattern is served (control)' );
    like( $body, qr/welcome868/, 'guard: control body is the declared custom target' );
}
{
    my ( $code, $type, $body ) = dispatch_get('/system/status');
    is( $code, 200, 'D1: /system/status answers' );
    like( $body, qr/welcome866/,
        'D1: custom route declared for /system/status is served, not the built-in status payload' );
}

# --- D2: handler results never fall through -------------------------
{
    my ( $code, $type, $body ) = dispatch_get('/js/websocket.js');
    is( $code, 200, 'premise: the custom js target /js/websocket.js is served directly' );
    my ( $gcode, $gtype, $gbody ) = dispatch_get('/js/ghost866.js');
    is( $gcode, 200,
        'D2: built-in 404 for /js/ghost866.js falls through to its declared custom route' );
    is( $gbody, $body, 'D2: fallthrough serves the declared custom js target body' );
}
{
    my ( $code, $type, $body ) = dispatch_get('/app/ghost866');
    like( $body, qr/welcome867/,
        'D2: built-in /app result for /app/ghost866 falls through to its declared custom route' );
}

# --- D2, remaining built-in families (Faye pin attack F3): /css rides
# the /js static branch; /ajax and /skill are built-in handlers whose
# 404s likewise never fell through to a custom route declared for
# their paths, so a fix covering only the families above would green
# every pin with the defect standing in these three.
{
    my ( $ccode, $ctype, $cbody ) = dispatch_get('/css/ghost866.css');
    is( $ccode, 200,
        'D2: built-in 404 for /css/ghost866.css falls through to its declared custom route' );
    my ( $jcode, $jtype, $jbody ) = dispatch_get('/js/jquery.js');
    is( $cbody, $jbody, 'D2: fallthrough serves the declared custom css target body' );
}
{
    my ( $acode, $atype, $abody ) = dispatch_get('/ajax/ghost866');
    is( $acode, 200,
        'D2: built-in ajax 404 for /ajax/ghost866 falls through to its declared custom route' );
    like( $abody, qr/welcome870/,
        'D2: fallthrough serves the declared custom ajax target' );
}
{
    my ( $scode, $stype, $sbody ) = dispatch_get('/skill/ghost866/run');
    is( $scode, 200,
        'D2: built-in skill 404 for /skill/ghost866/run falls through to its declared custom route' );
    like( $sbody, qr/welcome869/,
        'D2: fallthrough serves the declared custom skill target' );
}

# --------------------------------------------------------------------
# Runtime-layer staging (D3 and D4): a paths stand-in exposing the
# layer list, exactly as the investigation probe staged it.
# --------------------------------------------------------------------

package Issue866Paths;
sub new { my ( $class, @layers ) = @_; return bless { layers => \@layers }, $class }
sub config_layers { return @{ $_[0]->{layers} } }

package Issue866Manager;
sub new { my ( $class, $paths ) = @_; return bless { paths => $paths }, $class }

package main;

sub runtime_dispatcher {
    my (@layer_dirs) = @_;
    my $p = Issue866Paths->new(@layer_dirs);
    return Developer::Dashboard::SkillDispatcher->new(
        manager => Issue866Manager->new($p) );
}

sub runtime_layer {
    my ( $name, $json ) = @_;
    my $dir = File::Spec->catdir( $base, $name );
    make_path($dir);
    write_file( File::Spec->catfile( $dir, 'routes.json' ), $json );
    return $dir;
}

# --- D3: runtime re-dispatch escapes kind ---------------------------
{
    my $layer = runtime_layer( 'kind-layer', <<'EOF' );
{
   "version" : 1,
   "app" : {
      "kindapp" : { "path" : "/kind866" }
   },
   "others" : {
      "kindother.txt" : { "path" : "/kind866" }
   }
}
EOF
    my $d = runtime_dispatcher($layer);
    my $spec = $d->resolve_custom_route_path('/kind866');
    ok( $spec, 'premise: /kind866 resolves inside one runtime layer' );
    is( $spec->{kind}, 'app',
        'D3: app-first kind order binds runtime entries - /kind866 resolves as app, not others' );
}
{
    my $layer = runtime_layer( 'kind-guard-layer', <<'EOF' );
{
   "version" : 1,
   "others" : {
      "guardother.txt" : { "path" : "/guard866" }
   }
}
EOF
    my $d = runtime_dispatcher($layer);
    my $spec = $d->resolve_custom_route_path('/guard866');
    is( $spec && $spec->{kind}, 'others',
        'guard: a path declared under one kind only resolves as that kind' );
}

# --- D4: runtime duplicates never die -------------------------------
{
    my $l1 = runtime_layer( 'duppath-layer1', <<'EOF' );
{
   "version" : 1,
   "app" : {
      "dupapp" : { "path" : "/dup866" }
   }
}
EOF
    my $l2 = runtime_layer( 'duppath-layer2', <<'EOF' );
{
   "/dup866" : "/app/dupother"
}
EOF
    my $d = runtime_dispatcher( $l1, $l2 );
    my $spec = eval { $d->resolve_custom_route_path('/dup866') };
    my $err = $@;
    ok( !defined $spec && $err ne '',
        'D4: a runtime path declared in two layers dies instead of silently serving a winner' );
    like( $err, qr/duplicate/i, 'D4: the duplicate-path death names itself a duplicate' );
    like( $err, qr{dup866},     'D4: the duplicate-path death names the duplicated path' );
}
{
    # Issue 897, Faye pin attack F1 on c01cec832: a path claim can
    # also arrive through a typed entry aliases list. A claims loop
    # rebuilt on canonical paths only would miss that claim entirely,
    # so the cross-layer duplication below must still die: /dup897 is
    # claimed canonically by the flat layer and through the typed
    # entry aliases list in the other layer.
    my $l1 = runtime_layer( 'dupalias-layer1', <<'EOF' );
{
   "version" : 1,
   "app" : {
      "canon897" : { "path" : "/canon897", "aliases" : ["/dup897"] }
   }
}
EOF
    my $l2 = runtime_layer( 'dupalias-layer2', <<'EOF' );
{
   "/dup897" : "/app/other897"
}
EOF
    my $d = runtime_dispatcher( $l1, $l2 );
    my $premise = eval { $d->resolve_custom_route_path('/canon897') };
    is( $premise && $premise->{route_id}, 'canon897',
        'premise: the typed entry canonical path answers - its aliases claim is staged' );
    my $spec = eval { $d->resolve_custom_route_path('/dup897') };
    my $err = $@;
    ok( !defined $spec && $err ne '',
        'D4/897: a path claimed canonically in one layer and through a typed entry aliases list in another dies instead of silently serving a winner' );
    like( $err, qr/duplicate/i, 'D4/897: the aliases-claim death names itself a duplicate' );
    like( $err, qr{dup897},     'D4/897: the aliases-claim death names the duplicated path' );
}
{
    # Issue 897, Faye delta re-attack R2 on 24bbe13be: an alias
    # claim must count against other alias claims too, not only
    # against canonical paths. A claims loop that counts an alias
    # only when it is some entry canonical path would let the
    # staging below resolve silently to a winner: /both897 sits
    # in the aliases lists of typed entries in two layers, and
    # is no entry canonical path anywhere.
    my $l1 = runtime_layer( 'dupalias2-layer1', <<'EOF' );
{
   "version" : 1,
   "app" : {
      "alia897" : { "path" : "/alia897", "aliases" : ["/both897"] }
   }
}
EOF
    my $l2 = runtime_layer( 'dupalias2-layer2', <<'EOF' );
{
   "version" : 1,
   "app" : {
      "alib897" : { "path" : "/alib897", "aliases" : ["/both897"] }
   }
}
EOF
    my $d = runtime_dispatcher( $l1, $l2 );
    my $premise = eval { $d->resolve_custom_route_path('/alia897') };
    is( $premise && $premise->{route_id}, 'alia897',
        'premise: the first typed entry canonical path answers - its aliases claim is staged' );
    my $spec = eval { $d->resolve_custom_route_path('/both897') };
    my $err = $@;
    ok( !defined $spec && $err ne '',
        'D4/897: a path claimed through the aliases lists of typed entries in two layers dies instead of silently serving a winner' );
    like( $err, qr/duplicate/i, 'D4/897: the alias-versus-alias death names itself a duplicate' );
    like( $err, qr{both897},    'D4/897: the alias-versus-alias death names the duplicated path' );
}
{
    # Issue 897, Faye round-three re-attack R3 on d09500f80: every
    # D4 staging above uses exactly two layers. A claims loop that
    # counts only the first two files would let a duplication whose
    # second claim sits in the third layer resolve silently to a
    # winner. The competing claims below are split across layers 1
    # and 3 - an aliases-list claim in layer 1, a canonical claim
    # in layer 3 - with an unrelated layer between, and the death
    # must still fire on them.
    my $l1 = runtime_layer( 'dupdeep-layer1', <<'EOF' );
{
   "version" : 1,
   "app" : {
      "deepa897" : { "path" : "/deepa897", "aliases" : ["/deep897"] }
   }
}
EOF
    my $l2 = runtime_layer( 'dupdeep-layer2', <<'EOF' );
{
   "/mid897" : "/app/mid897"
}
EOF
    my $l3 = runtime_layer( 'dupdeep-layer3', <<'EOF' );
{
   "/deep897" : "/app/deepother897"
}
EOF
    my $d = runtime_dispatcher( $l1, $l2, $l3 );
    my $premise = eval { $d->resolve_custom_route_path('/deepa897') };
    is( $premise && $premise->{route_id}, 'deepa897',
        'premise: the first-layer canonical path answers - its aliases claim is staged' );
    my $spec = eval { $d->resolve_custom_route_path('/deep897') };
    my $err = $@;
    ok( !defined $spec && $err ne '',
        'D4/897: a path claimed through an aliases list in the first layer and canonically in the third dies instead of silently serving a winner' );
    like( $err, qr/duplicate/i, 'D4/897: the three-layer death names itself a duplicate' );
    like( $err, qr{deep897},    'D4/897: the three-layer death names the duplicated path' );
}
{
    # Issue 897, Faye round-four re-attack R4 on 80c1e9401: the
    # depth ladder has no natural top. Round three closed the
    # first-two-files claims loop with a fixed three-layer cell,
    # and a loop counting only the first three files greens all
    # 75 while a duplication whose second claim sits in the
    # fourth layer resolves silently - one more rung would only
    # invite the next. This family therefore generates its
    # layers instead of staging a fixed depth: the first layer
    # always carries the aliases-list claim, the second claim is
    # placed at each depth from 2 to 8 in turn, and the layers
    # between are generated unrelated layers. The death and its
    # naming are asserted at every depth, beside the premise
    # that the first-layer canonical path answers. A fix bounded
    # at any depth inside the sweep reds; only a claims loop
    # with no depth constant passes whole.
    for my $depth ( 2 .. 8 ) {
        my @layers;
        push @layers, runtime_layer( "sweep$depth-layer1", <<'EOF' );
{
   "version" : 1,
   "app" : {
      "sweepa897" : { "path" : "/sweepa897", "aliases" : ["/sweep897"] }
   }
}
EOF
        for my $i ( 2 .. $depth - 1 ) {
            push @layers, runtime_layer( "sweep$depth-layer$i",
                "{\n   \"/filler${depth}x$i\" : \"/app/filler${depth}x$i\"\n}\n" );
        }
        push @layers, runtime_layer( "sweep$depth-layer$depth",
            "{\n   \"/sweep897\" : \"/app/sweepother897\"\n}\n" );
        my $d = runtime_dispatcher(@layers);
        my $premise = eval { $d->resolve_custom_route_path('/sweepa897') };
        is( $premise && $premise->{route_id}, 'sweepa897',
            "premise: the first-layer canonical path answers with the second claim at depth $depth - its aliases claim is staged" );
        my $spec = eval { $d->resolve_custom_route_path('/sweep897') };
        my $err = $@;
        ok( !defined $spec && $err ne '',
            "D4/897: a duplication whose second claim sits in layer $depth dies instead of silently serving a winner" );
        like( $err, qr/duplicate/i, "D4/897: the depth $depth death names itself a duplicate" );
        like( $err, qr{sweep897},    "D4/897: the depth $depth death names the duplicated path" );
    }
}
{
    # Issue 897 (Ryan's ruling on Gitar's PR 893 point): the target
    # death is scoped to duplicate PATH claims. The same path claimed
    # in two layers, carrying the same target in both, dies at its
    # own resolution - its resolution reaches a target claimed for
    # that same path in another layer. Distinct paths sharing one
    # target are the alias shape in the next block, not this one.
    my $l1 = runtime_layer( 'duptarget-layer1', <<'EOF' );
{
   "/targ866" : "/app/shared866"
}
EOF
    my $l2 = runtime_layer( 'duptarget-layer2', <<'EOF' );
{
   "/targ866" : "/app/shared866"
}
EOF
    my $d = runtime_dispatcher( $l1, $l2 );
    my $spec = eval { $d->resolve_custom_route_path('/targ866') };
    my $err = $@;
    ok( !defined $spec && $err ne '',
        'D4/897: the same path claimed in two layers with the same target dies at its own resolution' );
    like( $err, qr/duplicate/i, 'D4/897: the same-path death names itself a duplicate' );
    like( $err, qr{targ866},    'D4/897: the same-path death names the duplicated path' );
}
{
    # Issue 897 alias shape: two distinct paths sharing one flat
    # target is a legitimate alias, not a duplicate - both paths
    # answer, and an unrelated path in the same layers answers too.
    my $l1 = runtime_layer( 'alias-layer1', <<'EOF' );
{
   "/share897a" : "/app/shared897",
   "/uniq897"   : "/app/uniqtd897"
}
EOF
    my $l2 = runtime_layer( 'alias-layer2', <<'EOF' );
{
   "/share897b" : "/app/shared897",
   "/only897b"  : "/app/onlytd897"
}
EOF
    my $d = runtime_dispatcher( $l1, $l2 );
    my $premise = $d->resolve_custom_route_path('/only897b');
    is( $premise && $premise->{route_id}, 'onlytd897',
        'premise: a path declared only in the second alias layer resolves - both layers are read' );
    my $uniq = $d->resolve_custom_route_path('/uniq897');
    is( $uniq && $uniq->{route_id}, 'uniqtd897',
        '897: an unrelated path in the alias layers still answers' );
    my $speca = eval { $d->resolve_custom_route_path('/share897a') };
    is( $speca && $speca->{route_id}, 'shared897',
        '897: the first distinct path sharing one flat target answers - a shared target is an alias, not a duplicate' );
    my $specb = eval { $d->resolve_custom_route_path('/share897b') };
    is( $specb && $specb->{route_id}, 'shared897',
        '897: the second distinct path sharing one flat target answers - a shared target is an alias, not a duplicate' );
}
{
    my $l1 = runtime_layer( 'distinct-layer1', <<'EOF' );
{
   "/distinct866" : "/app/distinctok"
}
EOF
    my $l2 = runtime_layer( 'distinct-layer2', <<'EOF' );
{
   "/other866" : "/app/otherok"
}
EOF
    my $d = runtime_dispatcher( $l1, $l2 );
    my $spec = $d->resolve_custom_route_path('/distinct866');
    is( $spec && $spec->{route_id}, 'distinctok',
        'guard: distinct runtime paths in distinct layers still resolve' );
    my $spec2 = $d->resolve_custom_route_path('/other866');
    is( $spec2 && $spec2->{route_id}, 'otherok',
        'guard: the second distinct runtime path still resolves' );
}

# --------------------------------------------------------------------
# Finding 1 (Gitar on PR 891; Ryan's ruling): the runtime duplicate
# death is scoped to the duplicated path's own resolution. A request
# whose path is not the duplicate must never die for it - resolution
# proceeds for every unaffected road, built-in and custom alike -
# and the death fires only when the requested path's own resolution
# reaches the duplicate. Staged exactly as the Gitar probe staged
# it: two real config layers (configs + overlay) read through the
# env, the overlay re-declaring a path the configs layer declares,
# judged through a full Web::App dispatch. At the implementation
# head ea8c678e the loader death fires for every road, so the
# unaffected-roads cells below are red there by design; the
# duplicated path's own death cells are green there, because that
# behaviour stands.
# --------------------------------------------------------------------
{
    my $f1cfg = File::Spec->catdir( $base, 'f1-configs' );
    my $f1ovl = File::Spec->catdir( $base, 'f1-overlay' );
    make_path( $f1cfg, $f1ovl );
    write_file( File::Spec->catfile( $f1cfg, 'routes.json' ), <<'EOF' );
{
   "/dup866f1"   : "/app/duptargetf1",
   "/plain866f1" : "/app/welcomef1"
}
EOF
    write_file( File::Spec->catfile( $f1cfg, 'api.json' ),
        JSON::XS->new->encode( { 'probe-client' => { secret => 'probe-secret', ajax => ['/ajax/status'] } } ) . "\n" );
    write_file( File::Spec->catfile( $f1cfg, 'config.json' ),
        JSON::XS->new->encode( { web => { no_editor => 0, no_indicators => 0 } } ) . "\n" );
    write_file( File::Spec->catfile( $f1ovl, 'routes.json' ), <<'EOF' );
{
   "/dup866f1" : "/app/otherdupf1"
}
EOF

    local $ENV{DEVELOPER_DASHBOARD_CONFIGS}        = $f1cfg;
    local $ENV{DEVELOPER_DASHBOARD_CONFIG_OVERLAY} = $f1ovl;

    my $f1paths = Developer::Dashboard::PathRegistry->new(
        workspace_roots => [], project_roots => [] );
    my $f1files = Developer::Dashboard::FileRegistry->new( paths => $f1paths );
    my $f1config = Developer::Dashboard::Config->new(
        files => $f1files, paths => $f1paths );
    my $f1pages = Developer::Dashboard::PageStore->new( paths => $f1paths );
    my $f1indicators =
      Developer::Dashboard::IndicatorStore->new( paths => $f1paths );
    my $f1runtime = Developer::Dashboard::PageRuntime->new(
        files => $f1files, paths => $f1paths,
        aliases => $f1config->path_aliases );
    my $f1auth = Developer::Dashboard::Auth->new(
        files => $f1files, paths => $f1paths );
    my $f1actions = Developer::Dashboard::ActionRunner->new(
        files => $f1files, paths => $f1paths );
    my $f1resolver = Developer::Dashboard::PageResolver->new(
        actions => $f1actions, config => $f1config,
        pages => $f1pages, paths => $f1paths );
    my $f1prompt = Developer::Dashboard::Prompt->new(
        paths => $f1paths, indicators => $f1indicators );
    my $f1sessions =
      Developer::Dashboard::SessionStore->new( paths => $f1paths );
    my $f1app = Developer::Dashboard::Web::App->new(
        actions => $f1actions, auth => $f1auth, config => $f1config,
        pages => $f1pages, prompt => $f1prompt, resolver => $f1resolver,
        runtime => $f1runtime, sessions => $f1sessions );

    my $f1_dispatch_get = sub {
        my ($path) = @_;
        my $res = eval {
            $f1app->dispatch_request(
                path        => $path,
                method      => 'GET',
                query       => '',
                body        => '',
                headers     => { host => '127.0.0.1' },
                remote_addr => '127.0.0.1',
            );
        };
        return ( 'DIED', '', $@ ) if $@;
        return @{ $res || [] };
    };

    my @f1layers = $f1paths->config_layers;
    is_deeply( \@f1layers, [ $f1cfg, $f1ovl ],
        'premise: the app under judgement reads exactly the two staged config layers' );
    my $f1layer1 = do {
        open my $fh, '<', File::Spec->catfile( $f1cfg, 'routes.json' )
          or die "read f1 layer1: $!";
        local $/;
        <$fh>;
    };
    ok( index( $f1layer1, '/dup866f1' ) >= 0
          && index( $f1layer1, '/plain866f1' ) >= 0,
        'premise: the configs layer declares the duplicated path and the unaffected custom path' );
    my $f1layer2 = do {
        open my $fh, '<', File::Spec->catfile( $f1ovl, 'routes.json' )
          or die "read f1 layer2: $!";
        local $/;
        <$fh>;
    };
    ok( index( $f1layer2, '/dup866f1' ) >= 0,
        'premise: the overlay layer re-declares the duplicated path, so the duplicate stands' );

    {
        my ( $code, $type, $err ) = $f1_dispatch_get->('/dup866f1');
        is( $code, 'DIED',
            'F1: a request for the duplicated path itself dies - the death fires on its own resolution' );
        like( $err, qr/duplicate/i,
            'F1: the duplicated-path death names itself a duplicate' );
        like( $err, qr{dup866f1},
            'F1: the duplicated-path death names the duplicated path' );
    }
    {
        my ( $code, $type, $body ) = $f1_dispatch_get->('/system/status');
        is( $code, 200,
            'F1: a built-in road unaffected by the duplicate answers while the duplicate stands' );
    }
    {
        my ( $code, $type, $body ) = $f1_dispatch_get->('/plain866f1');
        is( $code, 200,
            'F1: a different custom road unaffected by the duplicate answers while the duplicate stands' );
        like( $body, qr/welcomef1/,
            'F1: the unaffected custom road serves its declared custom target' );
    }
}

# --------------------------------------------------------------------
# D5: the real app.psgi, loaded in a child process with staged
# operator config; the child captures the objects app.psgi builds.
# --------------------------------------------------------------------
{
    my $base5 = tempdir( 'dd-866-psgi-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
    my $home5 = File::Spec->catdir( $base5, 'home' );
    my $cfg5  = File::Spec->catdir( $base5, 'configs' );
    my $ws5   = File::Spec->catdir( $base5, 'ws866' );
    make_path( $home5, $cfg5, $ws5 );
    write_file( File::Spec->catfile( $cfg5, 'api.json' ),
        JSON::XS->new->encode( { 'probe-client' => { secret => 'probe-secret', ajax => ['/ajax/status'] } } ) . "\n" );
    write_file( File::Spec->catfile( $cfg5, 'config.json' ),
        JSON::XS->new->canonical->encode( {
            web => { no_editor => 1, no_indicators => 1, workers => 3, ssl => 1,
                     ssl_subject_alt_names => ['dd866.local'] },
            path_aliases => { ws866 => $ws5 },
        } ) . "\n" );

    my $child = <<'CHILD';
use strict;
use warnings;
require File::Spec;
my ( $base, $repo, $ws ) = @ARGV;
my $home = File::Spec->catdir( $base, 'home' );
my $cfg  = File::Spec->catdir( $base, 'configs' );
$ENV{HOME} = $home;
$ENV{DEVELOPER_DASHBOARD_CONFIGS} = $cfg;
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::Config;
my $ppaths = Developer::Dashboard::PathRegistry->new( workspace_roots => [], project_roots => [] );
my $pfiles = Developer::Dashboard::FileRegistry->new( paths => $ppaths );
my $pconfig = Developer::Dashboard::Config->new( files => $pfiles, paths => $ppaths );
print "CONFIG_API_KEYS=", scalar( keys %{ $pconfig->api_keys } ), "\n";
my $pws = eval { $pconfig->web_settings } || {};
print "CONFIG_NO_EDITOR=", ( $pws->{no_editor} ? 1 : 0 ), "\n";
print "CONFIG_WORKERS=", ( $pws->{workers} // 'none' ), "\n";
print "CONFIG_SSL=", ( $pws->{ssl} ? 1 : 0 ), "\n";
print "CONFIG_SANS=", join( ',', @{ $pws->{ssl_subject_alt_names} || [] } ), "\n";
require Developer::Dashboard::Web::App;
require Developer::Dashboard::Web::Server;
my ( @registries, $captured_app, $captured_server );
{
    no warnings 'redefine';
    no warnings 'once';
    my $orig_reg = Developer::Dashboard::PathRegistry->can('new');
    *Developer::Dashboard::PathRegistry::new = sub {
        my $self = $orig_reg->(@_);
        push @registries, $self;
        return $self;
    };
    my $orig_app = Developer::Dashboard::Web::App->can('new');
    *Developer::Dashboard::Web::App::new = sub {
        my $self = $orig_app->(@_);
        $captured_app = $self;
        return $self;
    };
    my $orig_srv = Developer::Dashboard::Web::Server->can('new');
    *Developer::Dashboard::Web::Server::new = sub {
        my $self = $orig_srv->(@_);
        $captured_server = $self;
        return $self;
    };
}
my $app_psgi = File::Spec->catfile( $repo, 'app.psgi' );
local $0 = $app_psgi;
my $psgi = do $app_psgi;
die "app.psgi load failed: $@" if $@;
die "app.psgi returned no psgi app\n" if !$psgi;
print "APP_API_KEYS=", scalar( keys %{ $captured_app->_api_keys } ), "\n";
print "APP_EDITOR_DISABLED=", $captured_app->_editor_disabled, "\n";
print "APP_INDICATORS_DISABLED=", $captured_app->_indicators_disabled, "\n";
print "APP_CONFIG_COLLECTORS=",
  ( $captured_app->{config} && $captured_app->{config}->can('collectors') ? 1 : 0 ), "\n";
print "SERVER_PATHS=", ( $captured_server->{paths} ? ref( $captured_server->{paths} ) : 'none' ), "\n";
print "SERVER_WORKERS=", $captured_server->{workers}, "\n";
print "SERVER_SSL=", $captured_server->{ssl}, "\n";
print "SERVER_SANS=", join( ',', @{ $captured_server->{ssl_subject_alt_names} || [] } ), "\n";
my $reg = $registries[0];
my $dump = '';
if ( $reg && $reg->can('all_paths') ) {
    my $all = eval { $reg->all_paths } || {};
    require Data::Dumper;
    $dump = Data::Dumper->new( [$all], ['all'] )->Terse(1)->Dump;
}
print "REG_WS866=",
  ( $reg && ( index( $dump, $ws ) >= 0 || ( grep { $_ eq $ws } $reg->workspace_roots ) ) ? 1 : 0 ), "\n";
my $spaths = $captured_server->{paths};
my $sdump  = '';
if ( $spaths && $spaths->can('all_paths') ) {
    require Data::Dumper;
    my $sall = eval { $spaths->all_paths } || {};
    $sdump = Data::Dumper->new( [$sall], ['all'] )->Terse(1)->Dump;
}
print "SERVER_PATHS_WS866=",
  ( $spaths && ( index( $sdump, $ws ) >= 0 || ( grep { $_ eq $ws } $spaths->workspace_roots ) ) ? 1 : 0 ), "\n";
CHILD

    my ( $child_fh, $child_file ) = tempfile( 'dd-866-child-XXXXXX', SUFFIX => '.pl', TMPDIR => 1, UNLINK => 0 );
    print {$child_fh} $child or die "write $child_file: $!";
    close $child_fh or die "close $child_file: $!";
    my ( $stdout, $stderr, $exit ) = capture {
        system $^X,
          '-I' . File::Spec->catdir( $repo, 'lib' ),
          '-I' . File::Spec->catdir( $repo, 'blib', 'lib' ),
          '-I' . File::Spec->catdir( $repo, 'blib', 'arch' ),
          $child_file, $base5, $repo, $ws5;
        return $? >> 8;
    };
    unlink $child_file;
    my %got = map { /^([A-Z0-9_]+)=(.*)$/ ? ( $1 => $2 ) : () } split /\n/, $stdout;

    is( $exit, 0, 'premise: the app.psgi child process runs clean' )
      or diag "child stderr: $stderr";
    is( $got{CONFIG_API_KEYS},  1,           'premise: staged config reads the API key for the child' );
    is( $got{CONFIG_NO_EDITOR}, 1,           'premise: staged config reads no_editor for the child' );
    is( $got{CONFIG_WORKERS},   3,           'premise: staged config reads web workers=3 for the child' );
    is( $got{CONFIG_SSL},       1,           'premise: staged config reads web ssl=1 for the child' );
    is( $got{CONFIG_SANS},      'dd866.local', 'premise: staged config reads the SAN alias for the child' );

    is( $got{APP_API_KEYS}, 1,
        'D5: the app app.psgi builds sees the staged API key - the machine API is not dead' );
    is( $got{APP_EDITOR_DISABLED}, 1,
        'D5: the app app.psgi builds honours web no_editor=1' );
    is( $got{APP_INDICATORS_DISABLED}, 1,
        'D5: the app app.psgi builds honours web no_indicators=1' );
    is( $got{APP_CONFIG_COLLECTORS}, 1,
        'D5: the app app.psgi builds holds a config service that can sync collectors' );
    is( $got{SERVER_PATHS}, 'Developer::Dashboard::PathRegistry',
        'D5: the server app.psgi builds carries the path registry, so skill lib/Dashboard.pm routes can load' );
    is( $got{SERVER_PATHS_WS866}, 1,
        'D5: the registry the server app.psgi builds resolves the configured workspace root - the server is not handed a second, wrong registry' );
    is( $got{SERVER_WORKERS}, 3,
        'D5: the server app.psgi builds takes the configured web worker count' );
    is( $got{SERVER_SSL}, 1,
        'D5: the server app.psgi builds takes the configured web ssl flag, so the SSL redirect exists' );
    is( $got{SERVER_SANS}, 'dd866.local',
        'D5: the server app.psgi builds takes the configured SSL subject alternative names' );
    is( $got{REG_WS866}, 1,
        'D5: the registry app.psgi builds resolves the configured workspace root, not only the hardcoded home trio' );
}

done_testing();

__END__

=pod

=head1 NAME

1306-issue866-custom-routes-psgi.t - TDD pins for issue 866 custom routes and app.psgi defects

=head1 PURPOSE

Pins, one section per named defect of issue 866 (588 group 6), each
staged from Marta's investigation at master c337db07: D1 built-in
patterns shadowing custom paths, D2 handler results with no
fallthrough to custom routes, D3 runtime re-dispatch escaping kind,
D4 runtime duplicates never dying, and D5 app.psgi building the web
app without config or indicators and the server without paths,
workers, SSL or subject alternative names on hardcoded roots.

=head1 WHY IT EXISTS

The ticket's acceptance criteria require every named defect gone on
master, proven TDD-first. These pins are red at master for exactly
the named defects and green only when each defect is fixed at full
strength; the guards and premises around them are green at master
and must stay green.

=head1 WHEN TO USE

Run on the issue 866 TDD branch and again at the implementation head
until every cell is green, together with the neighbouring web and
skill suites.

=head1 HOW TO USE

  prove -lv t/1306-issue866-custom-routes-psgi.t

=head1 WHAT USES IT

The issue 866 pair's workflow: Ryan's branch check, the cross-pair
pin attack, Pavel's implementation, and Marta's hostile read.

=head1 EXAMPLES

  prove -lv t/1306-issue866-custom-routes-psgi.t t/654-app-psgi-bootstrap.t

=cut
