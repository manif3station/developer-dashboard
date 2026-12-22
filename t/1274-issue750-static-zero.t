# Issue 750 pins: a static file named exactly 0.
#
# Re-census against merged 727, master 7a67221382ba (20 Dec
# 2026), each seat judged on code and staged below where it
# survives. DISCHARGED by 727, never re-fixed here: the
# routes.json normaliser judges a target by defined-and-length
# (SkillDispatcher 2569, no uncaught Missing target for 0),
# and both route-spec lookups judge kind, skill and target by
# length (Web::App _skill_route_spec, SkillDispatcher
# skill_route_spec) - proven in-file by the target-0 entries
# loading beside ordinary controls and unknown paths staying
# unharmed, and by the declared type cell once the file seats
# let 0 through. SURVIVING, pinned red: prefixed static
# ($args{file} || ''), skill static response (same), App
# _skill_static_file_path (!$file), SkillDispatcher
# skill_static_file_path (!$file), and runtime custom
# dispatch (($spec->{file} || '') dispatches /js/). Restoring
# any one reds by name: public, skill, shadow or runtime
# cells respectively.
#
# Whole static file-name census, judged seat by seat: the
# dispatch and Dancer regexes capture (.+) so 0 arrives; the
# jquery/websocket name check truth-tests into an eq against
# fixed names, where 0 and empty answer alike and the real
# file travels in %args untouched, so no seat stands there;
# segment splitting greps ne ''; validated_path_segments
# passes 0; the serving core, containment and content type
# already serve 0 direct (premise cell); _serve refuses ..
# by pattern, never truth; skill_static_roots truth-tests
# skill and TYPE only (type 0, req7 unchanged whole and pinned
# staged below: no route family even with public/0/0 standing,
# prefixed and skill APIs refuse it, while the direct serving
# core alone already answers it - that standing split is the
# truth this ticket neither widens nor narrows); the routes
# loaders truth-test skill and kind only. A skill NAMED 0 is
# issue 748 whole - nothing here seeds one, and the skill
# name truth tests beside the file seats are that ticket's
# seam, named never absorbed. Ajax 0 is 727, not duplicated.
#
# Outcome only: the real app over a real home, every file its
# own distinct bytes, so a 200 with a neighbour or a shadow
# can never green a cell.

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More tests => 58;

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

delete @ENV{ grep { /^DEVELOPER_DASHBOARD_/ } keys %ENV };
my $home = tempdir( CLEANUP => 1 );
$ENV{HOME} = $home;
chdir $home or die "chdir $home: $!";
diag "750 rig leg: $^O";

sub write_bytes {
    my ( $path, $content ) = @_;
    my ( undef, $dir, undef ) = File::Spec->splitpath($path);
    make_path($dir) if $dir;
    open my $fh, '>', $path or die "write $path: $!";
    binmode $fh;
    print {$fh} $content;
    close $fh or die "close $path: $!";
    return $path;
}

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
    pages    => $store,
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
my $root   = $paths->dashboards_root;
my $public = File::Spec->catdir( $root, 'public' );
make_path($root);

sub request {
    my (%args) = @_;
    my $r = eval {
        $app->handle(
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1' },
            %args,
        );
    };
    return [ 'DIED', '', $@ // '' ] if !$r;
    my $body = $r->[2];
    if ( ref($body) eq 'HASH' && ref( $body->{stream} ) eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return [ $r->[0], $r->[1] // '', $body // '' ];
}
sub diag_r { my ($r) = @_; return "answered $r->[0] $r->[1] " . substr( $r->[2], 0, 120 ) }
sub serves {
    my ( $r, $type, $bytes ) = @_;
    return $r->[0] == 200 && $r->[1] eq $type && $r->[2] eq $bytes;
}

# Direct API call judged whole: response, no die, no warning.
# An unguarded numeric or eq read of undef warns and reds by
# name; plain length of undef is silent and outcome-identical
# in Perl, so it is no fault to catch.
sub direct {
    my ( $method, %args ) = @_;
    my @warnings;
    my $r;
    {
        local $SIG{__WARN__} = sub { push @warnings, $_[0] };
        $r = eval { $app->$method(%args) };
    }
    return [ 'DIED', '', $@ // '' ] if !$r;
    return [ 'WARNED', '', join '', @warnings ] if @warnings;
    return [ @{$r}[ 0 .. 2 ] ];
}

my $JS  = 'application/javascript; charset=utf-8';
my $CSS = 'text/css; charset=utf-8';
my $BIN = 'application/octet-stream';
my $NF  = [ 404, 'text/plain; charset=utf-8', "Not Found\n" ];
my $BR  = [ 400, 'text/plain; charset=utf-8', "Bad Request\n" ];

my %pub = (
    js     => "PUBJSZERO750\n",
    css    => "PUBCSSZERO750\n",
    others => "PUBOTHZERO750\x00\xff\x01end\n",
);
my %skl = (
    js     => "SKLJSZERO750\n",
    css    => "SKLCSSZERO750\n",
    others => "SKLOTHZERO750\n",
);
my %type_of = ( js => $JS, css => $CSS, others => $BIN );
my $skill_pub = File::Spec->catdir(
    $paths->skills_root, 'skill750', 'dashboards', 'public' );

for my $t (qw(js css others)) {
    write_bytes( "$public/$t/0",    $pub{$t} );
    write_bytes( "$skill_pub/$t/0", $skl{$t} );
}
write_bytes( "$public/js/1",            "ONE750\n" );
write_bytes( "$public/js/00",           "ZZ750\n" );
write_bytes( "$public/js/0.js",         "ZEROJS750\n" );
write_bytes( "$public/js/plain750",     "PLAIN750\n" );
write_bytes( "$public/js/dir750/0",     "NESTED750\n" );
write_bytes( "$skill_pub/js/plain750",  "SKLPLAIN750\n" );
write_bytes( "$skill_pub/others/plain750", "SKLOTHPLAIN750\n" );
# Directory named 0 needs a tree with no file 0: a second skill.
my $dir_pub = File::Spec->catdir(
    $paths->skills_root, 'skill750d', 'dashboards', 'public' );
write_bytes( "$dir_pub/css/0/in.css", "IN750\n" );
write_bytes( "$dir_pub/js/0/0",       "ZEROZERO750\n" );
my $secret = write_bytes( "$home/secret750", "SECRET750\n" );
# Distinct secrets exactly where a decoded encoded dot segment
# would land, so a decoding mutant can never green on a missing
# file: one level from public/js is public/, two is the root.
write_bytes( "$public/secret750", "PUBSECRET750\n" );
write_bytes( "$root/secret750",   "ROOTSECRET750\n" );
# Type 0 staged distinct in both trees: a 404 below is then no
# road, never a missing file.
write_bytes( "$public/0/0",            "TYPEZERO750\n" );
write_bytes( "$skill_pub/0/plain750",  "SKLTYPEZERO750\n" );

ok( ( grep { -f "$public/$_/0" && -f "$skill_pub/$_/0" } qw(js css others) ) == 3
      && -f "$dir_pub/js/0/0" && -f $secret
      && -f "$public/secret750" && -f "$root/secret750"
      && -f "$public/0/0" && -f "$skill_pub/0/plain750",
    '750 premise: file 0 stands in every public and skill type beside distinct controls, a directory 0 tree and an outside secret' );

{
    my $r = eval { $app->static_file_response( type => 'js', file => '0' ) }
      || [ 'DIED', '', $@ // '' ];
    ok( serves( $r, $JS, $pub{js} ),
        '750 premise: the serving core already serves 0 direct with its own bytes, so containment and type are honest and only the carriers hide it' )
      or diag diag_r($r);
}

# Controls first, load-bearing: near names answer own bytes.
for my $case (
    [ '1',            '/js/1',                  $JS,  "ONE750\n" ],
    [ '00',           '/js/00',                 $JS,  "ZZ750\n" ],
    [ '0.js',         '/js/0.js',               $JS,  "ZEROJS750\n" ],
    [ 'ordinary',     '/js/plain750',           $JS,  "PLAIN750\n" ],
    [ 'nested dir/0', '/js/dir750/0',           $JS,  "NESTED750\n" ],
    [ 'skill plain',  '/js/skill750/plain750',  $JS,  "SKLPLAIN750\n" ],
    [ '0/in.css',     '/css/skill750d/0/in.css', $CSS, "IN750\n" ],
    [ '0/0',          '/js/skill750d/0/0',      $JS,  "ZEROZERO750\n" ],
  )
{
    my ( $name, $path, $type, $bytes ) = @$case;
    my $r = request( path => $path );
    ok( serves( $r, $type, $bytes ),
        "750 control: $name answers 200 with its own bytes and type alone" )
      or diag diag_r($r);
}

# Public 0, every type, query and POST on the standing terms.
for my $t (qw(js css others)) {
    my $r = request( path => "/$t/0" );
    ok( serves( $r, $type_of{$t}, $pub{$t} ),
        "750 public $t: a standing file named 0 serves 200 with its own bytes and right type, never 404" )
      or diag diag_r($r);
}
{
    my $q = request( path => '/js/0', query => 'v=750&x=0' );
    ok( serves( $q, $JS, $pub{js} ),
        '750 public query: file 0 beside a query still serves its own bytes' )
      or diag diag_r($q);
    my $ctl = request( path => '/js/plain750', method => 'POST', body => 'x=1' );
    my $p   = request( path => '/js/0',        method => 'POST', body => 'x=1' );
    ok( serves( $ctl, $JS, "PLAIN750\n" ),
        '750 POST premise: the standing static road answers an ordinary file to POST' )
      or diag diag_r($ctl);
    ok( serves( $p, $JS, $pub{js} ),
        '750 public POST: file 0 matches the standing static road exactly, own bytes' )
      or diag diag_r($p);
}

# Skill 0, every type, then the shadow: wrong file at 200 must
# be impossible. The plain shadow control proves precedence.
for my $t (qw(js css others)) {
    my $r = request( path => "/$t/skill750/0" );
    ok( serves( $r, $type_of{$t}, $skl{$t} ),
        "750 skill $t: a standing skill file named 0 serves 200 with its own bytes, never 404" )
      or diag diag_r($r);
}
{
    write_bytes( "$public/js/skill750/plain750", "SHADOWPLAIN750\n" );
    write_bytes( "$public/js/skill750/0",        "SHADOWZERO750\n" );
    my $ctl = request( path => '/js/skill750/plain750' );
    ok( serves( $ctl, $JS, "SKLPLAIN750\n" ),
        '750 shadow premise: skill-first precedence holds for an ordinary name over a standing public shadow' )
      or diag diag_r($ctl);
    my $r = request( path => '/js/skill750/0' );
    ok( serves( $r, $JS, $skl{js} ),
        '750 shadow: skill file 0 wins over the public shadow of the same name, the wrong file at 200 impossible' )
      or diag diag_r($r);
}

# Empty, missing, traversal, containment: unchanged.
{
    is_deeply( request( path => '/js/absent750' ), $NF,
        '750 missing: a missing public name keeps the exact 404' );
    is_deeply( request( path => '/js/skill750/absent750' ), $NF,
        '750 missing: a missing skill name keeps the exact 404' );
    my $empty = eval { $app->static_file_response( type => 'js', file => '' ) }
      || [ 'DIED', '', $@ // '' ];
    is_deeply( [ @{$empty}[ 0 .. 2 ] ], $NF,
        '750 empty: an empty file name still refuses with the exact 404, length never inventing a file' );
    my $sk_empty = eval {
        $app->skill_static_file_response(
            skill_name => 'skill750', type => 'js', file => '' );
    } || [ 'DIED', '', $@ // '' ];
    is_deeply( [ @{$sk_empty}[ 0 .. 2 ] ], $NF,
        '750 empty skill: an empty skill file name keeps the exact 404' );
    # Absent and undef, prefixed and skill: exact 404, no die,
    # no warning. The direct core is not claimed here: it warns
    # on undef today, pre-existing, and this ticket changes no
    # serving core.
    is_deeply( direct( 'prefixed_static_file_response', type => 'js' ), $NF,
        '750 absent: a prefixed call with no file argument keeps the exact 404, no die or warning' );
    is_deeply( direct( 'prefixed_static_file_response', type => 'js', file => undef ), $NF,
        '750 undef: a prefixed undef file keeps the exact 404, length never read unguarded' );
    is_deeply(
        direct( 'skill_static_file_response', skill_name => 'skill750', type => 'js' ), $NF,
        '750 absent skill: a skill call with no file argument keeps the exact 404, no die or warning' );
    is_deeply(
        direct( 'skill_static_file_response',
            skill_name => 'skill750', type => 'js', file => undef ), $NF,
        '750 undef skill: a skill undef file keeps the exact 404, length never read unguarded' );
    is_deeply( request( path => '/js/../../secret750' ), $BR,
        '750 traversal: dot-dot toward the outside secret is refused with the exact 400, secret never served' );
    is_deeply( request( path => '/js/skill750/../../secret750' ), $BR,
        '750 traversal skill: dot-dot through the skill prefix is refused with the exact 400, never the secret' );
    is_deeply( request( path => '/js/%2e%2e/secret750' ), $NF,
        '750 encoded: a literal encoded dot segment is a name, exact 404 - decoding it would answer the 400 pattern or the staged public secret, never this' );
    is_deeply( request( path => '/js/%2e%2e/%2e%2e/secret750' ), $NF,
        '750 encoded chain: two encoded dot segments stay a name, exact 404, the staged root secret never reached' );
    SKIP: {
        my $esc_pub = "$public/js/escape750";
        my $esc_pub2 = File::Spec->catdir(
            $paths->skills_root, 'skill750e', 'dashboards', 'public', 'others' );
        make_path($esc_pub2);
        my $made = eval { symlink( $secret, $esc_pub ) && symlink( $secret, "$esc_pub2/0" ) };
        skip 'this machine cannot create symlinks; containment of 0 unjudged here, never a pass', 2
          if !$made || !-l $esc_pub || !-l "$esc_pub2/0";
        my $c = request( path => '/js/escape750' );
        ok( $c->[0] == 404 && index( $c->[2], 'SECRET750' ) < 0,
            '750 containment premise: an ordinary symlink escaping the public tree is refused' )
          or diag diag_r($c);
        my $r = request( path => '/others/skill750e/0' );
        ok( $r->[0] == 404 && index( $r->[2], 'SECRET750' ) < 0,
            '750 containment: a skill 0 that is a symlink outside its tree is refused on the same terms, length never widening containment' )
          or diag diag_r($r);
    }
}

# Routes seats after 727. Skill entry target 0 with a declared
# type: the entry loading and neighbours unharmed is the 727
# discharge in-file; the declared type and custom path are the
# surviving file seats.
{
    my $routes = File::Spec->catfile(
        $paths->skills_root, 'skill750', 'config', 'routes.json' );
    write_bytes( $routes,
        '{"others":{"0":{"path":"/v750/skillzero","type":"json"},'
          . '"plain750":{"path":"/v750/skillplain","type":"json"}}}' );
    my $ctl     = request( path => '/others/skill750/plain750' );
    my $unknown = request( path => '/gone750' );
    my $zero    = request( path => '/others/skill750/0' );
    my $custom  = request( path => '/v750/skillzero' );
    unlink $routes;
    ok( serves( $ctl, 'application/json; charset=utf-8', "SKLOTHPLAIN750\n" )
          && $unknown->[0] == 404,
        '750 routes premise: beside a target-0 entry the ordinary typed entry keeps its JSON type and an unknown path stays 404, no uncaught die (727 discharge)' )
      or diag diag_r($ctl) . '; unknown ' . diag_r($unknown);
    ok( serves( $zero, 'application/json; charset=utf-8', $skl{others} ),
        '750 routes declared type: skill others/0 keeps its declared JSON type on the ordinary road' )
      or diag diag_r($zero);
    ok( serves( $custom, 'application/json; charset=utf-8', $skl{others} ),
        '750 routes custom: the skill custom path to target 0 serves the real file with its declared type' )
      or diag diag_r($custom);
}
{
    my $routes = File::Spec->catfile( $paths->config_root, 'routes.json' );
    write_bytes( $routes,
        '{"/v750/zero":"/js/0","/v750/plain":"/js/plain750"}' );
    my $ctl     = request( path => '/v750/plain' );
    my $unknown = request( path => '/gone750' );
    my $zero    = request( path => '/v750/zero' );
    unlink $routes;
    ok( serves( $ctl, $JS, "PLAIN750\n" ) && $unknown->[0] == 404,
        '750 runtime premise: beside a runtime target-0 entry the control route answers and an unknown path stays 404 (727 discharge)' )
      or diag diag_r($ctl) . '; unknown ' . diag_r($unknown);
    ok( serves( $zero, $JS, $pub{js} ),
        '750 runtime dispatch: a runtime custom route to /js/0 names the real file, never dispatched to /js/ empty' )
      or diag diag_r($zero);
}

# Internal bookmark: the shared dispatch, pinned not assumed.
{
    write_bytes( "$root/book750",      "/js/0\n" );
    write_bytes( "$root/book750plain", "/js/plain750\n" );
    my $ctl = request( path => '/app/book750plain' );
    ok( serves( $ctl, $JS, "PLAIN750\n" ),
        '750 bookmark premise: a standing internal bookmark to an ordinary static file serves it' )
      or diag diag_r($ctl);
    my $r = request( path => '/app/book750' );
    ok( serves( $r, $JS, $pub{js} ),
        '750 bookmark: an internal bookmark naming /js/0 follows the same serving truth, own bytes' )
      or diag diag_r($r);
}

# Type 0, req7 unchanged whole, every road staged distinct so
# no 404 here is a missing file: no route family, prefixed and
# skill APIs refuse, the direct core alone already serves.
{
    is_deeply( request( path => '/0/0' ),
        [ 404, 'text/plain; charset=utf-8', "Not found\n" ],
        '750 type: /0/0 is no static road even with public/0/0 standing, the exact unknown-path 404' );
    is_deeply( direct( 'prefixed_static_file_response', type => '0', file => '0' ), $NF,
        '750 type prefixed: the prefixed API refuses type 0 standing, a file fix never widening the types' );
    is_deeply(
        direct( 'skill_static_file_response',
            skill_name => 'skill750', type => '0', file => 'plain750' ), $NF,
        '750 type skill: the skill API refuses type 0 for an ordinary standing name, type judged apart from the file' );
    my $r = direct( 'static_file_response', type => '0', file => '0' );
    ok( serves( $r, $BIN, "TYPEZERO750\n" ),
        '750 type direct: the direct serving core already answers type 0 with its own bytes today, unchanged and unclaimed by this ticket' )
      or diag diag_r($r);
}

# Composed 748 + 750 (recomposition onto master carrying 748):
# a skill named 0 AND a file named 0 in one tree. Neither suite
# alone stages both, so dispatch order, public shadow, custom
# target and refusals through skill 0 are pinned here. Type 0
# still refuses; the guards judge skill and file by defined and
# length, type by truth.
{
    my $z_pub = File::Spec->catdir(
        $paths->skills_root, '0', 'dashboards', 'public' );
    write_bytes( "$z_pub/js/plain750",     "ZPLAIN750\n" );
    write_bytes( "$z_pub/js/0",            "ZJSZERO750\n" );
    write_bytes( "$z_pub/css/0",           "ZCSSZERO750\n" );
    write_bytes( "$z_pub/others/0",        "ZOTHZERO750\n" );
    write_bytes( "$z_pub/others/plain750", "ZOTHPLAIN750\n" );
    write_bytes( "$z_pub/0/plain750",      "ZTYPEZERO750\n" );
    ok( -f "$z_pub/js/0" && -f "$z_pub/css/0" && -f "$z_pub/others/0"
          && -f "$z_pub/js/plain750" && -f "$z_pub/0/plain750",
        '750 composed premise: skill 0 stands with file 0 in every type, ordinary controls and a type-0 file' );
    my $ctl = request( path => '/js/0/plain750' );
    ok( serves( $ctl, $JS, "ZPLAIN750\n" ),
        '750 composed control: skill 0 ordinary name serves its own bytes (748 road honest)' )
      or diag diag_r($ctl);
    my $js = request( path => '/js/0/0' );
    ok( serves( $js, $JS, "ZJSZERO750\n" ),
        '750 composed js: /js/0/0 is skill 0 file 0, own bytes, never the standing public file 0' )
      or diag diag_r($js);
    my $oth = request( path => '/others/0/0' );
    ok( serves( $oth, $BIN, "ZOTHZERO750\n" ),
        '750 composed others: /others/0/0 serves skill 0 file 0 own bytes' )
      or diag diag_r($oth);
    my $pub = request( path => '/css/0' );
    ok( serves( $pub, $CSS, $pub{css} ),
        '750 composed public: public /css/0 still serves public bytes beside standing skill 0' )
      or diag diag_r($pub);
    # Public shadow needs a directory where the file stood; no
    # later cell reads public css/0 as a file.
    unlink "$public/css/0";
    write_bytes( "$public/css/0/0", "ZSHADOW750\n" );
    my $css = request( path => '/css/0/0' );
    ok( serves( $css, $CSS, "ZCSSZERO750\n" ),
        '750 composed shadow: skill 0 file 0 wins over the public shadow 0/0, wrong file at 200 impossible' )
      or diag diag_r($css);
    is_deeply(
        direct( 'skill_static_file_response',
            skill_name => '0', type => '0', file => 'plain750' ), $NF,
        '750 composed type: type 0 inside skill 0 still refuses exact 404, composition never widening types' );
    is_deeply( request( path => '/js/0/absent750' ), $NF,
        '750 composed absent: a missing name through skill 0 keeps the exact 404' );
    is_deeply( request( path => '/js/0/../../secret750' ), $BR,
        '750 composed traversal: dot-dot through skill 0 is the exact 400, secret never served' );
    # Direct-API empty/undef in skill 0 NOT gated: fallback
    # join(skill, '') names public file 0, but no wire caller
    # reaches it (prefixed needs non-empty skill file, custom
    # specs normalised); /js/0 wire is public rightly. Adjacent
    # direct-API seam named for Ryan, never a 750 residual.
    my $routes = File::Spec->catfile(
        $paths->skills_root, '0', 'config', 'routes.json' );
    write_bytes( $routes,
        '{"others":{"0":{"path":"/v750/z0","type":"json"},'
          . '"plain750":{"path":"/v750/zp","type":"json"}}}' );
    my $rctl = request( path => '/v750/zp' );
    my $rz   = request( path => '/v750/z0' );
    unlink $routes;
    ok( serves( $rctl, 'application/json; charset=utf-8', "ZOTHPLAIN750\n" ),
        '750 composed routes premise: skill 0 ordinary custom route keeps declared JSON' )
      or diag diag_r($rctl);
    ok( serves( $rz, 'application/json; charset=utf-8', "ZOTHZERO750\n" ),
        '750 composed routes: custom route to target 0 inside skill 0 serves the real file, declared type' )
      or diag diag_r($rz);
    write_bytes( "$root/book750c", "/js/0/0\n" );
    my $book = request( path => '/app/book750c' );
    ok( serves( $book, $JS, "ZJSZERO750\n" ),
        '750 composed bookmark: an internal bookmark naming /js/0/0 follows the same truth, own bytes' )
      or diag diag_r($book);
}

__END__

=encoding UTF-8

=head1 NAME

t/1274-issue750-static-zero.t - a static file named exactly 0

=head1 PURPOSE

Pins that a public or skill static file whose whole relative
name is exactly 0 serves its own bytes on js, css and others,
that skill-first precedence holds over a public shadow, that
routes.json target 0 keeps its declared type and runtime
dispatch names the real file, and that empty, missing,
traversal and containment refusals stand unchanged.

=head1 WHY IT EXISTS

Perl truth tests read the string 0 as nothing, so a legal
extensionless asset answered 404 standing, or the wrong
public file at 200 where a shadow stood. Issue 727 discharged
the routes normaliser and route-spec lookups; the file
carriers and runtime dispatch survived, re-censused in the
file header. A skill named 0 is issue 748, ajax 0 is 727.

=head1 WHEN TO USE

Run it when changing static serving, skill static resolution,
custom route dispatch, or bookmark forwarding.

=head1 HOW TO USE

Run it with prove from the checkout root, built first, as in
the examples. It stands its own temporary home and files, each
with distinct bytes; no server or network is needed. The
symlink cells skip by name where the machine cannot create
one; a skip is never a pass.

=head1 WHAT USES IT

The issue 750 pair, the cross-pair pin attack and hostile
read on the fix, and every later proof leg.

=head1 EXAMPLES

  prove -Iblib/lib -Iblib/arch -Ilib t/1274-issue750-static-zero.t
  prove -v -Iblib/lib -Iblib/arch -Ilib t/1274-issue750-static-zero.t

=cut
