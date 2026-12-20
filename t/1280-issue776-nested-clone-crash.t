# t/1280-issue776-nested-clone-crash.t
#
# Issue 776: on Windows x64 t/1076 dies silently between test 2
# and test 3 (exit 5, no die text, no END diagnostic, 3 of 3 on
# master in build 1525) in the nested go-routine spawn. A crash
# in-process kills the suite and names nothing, so every shape
# here runs in its own child process: a native crash reds exactly
# that cell, and the stage markers the child wrote (one file per
# stage, closed as written, so a crash cannot lose a buffered
# line) name the last seat reached. The ladder bounds the seam:
# plain spawn, channels, nested spawn with no JSON loaded at all,
# JSON loaded but no boolean, a boolean encoded before with no
# encode after, and the full t/1076 shape with the house encode
# after. The nearest living shape beside the first dying shape
# is the seam, on evidence from the leg that crashes.
#
# FINAL SEAM (builds 1531/1535/1537, Windows repeat 3 each):
# nested clone, channels, wait_all and destruct all live; the
# death is fresh JSON::XS construction itself in a bystander
# flipped by a nested spawn it did not make - bare ->new does
# not return (exit 5, or the same interval wedging as a HANG,
# once with new returning and utf8 wedging: never a clean
# setter seam). Cached/before-built encoders live; uncached
# house, stored read/write and options roads all die, clean
# payload, no boolean needed. Deciding pins 7,8,11,13,15,17,
# 19-25; controls/diagnosis 1-6,9,10,12,14,16,18. Cells 26-30
# (Maya pin attack): a second nested spawn after a first fresh
# success, fresh construction inside the inner routine and in
# the outer after it spawned the inner, the first json_decode
# after the flip (lazy decoder cache), and json_canonical_boolean
# as the first call through that decoder. Encoding is judged
# byte-exact (false singleton, non-ASCII UTF-8 bytes, canonical
# and pretty exact, label included, utf8 output unflagged) and a
# raw refusal must be the allow_blessed error, never any death.
#
# AC2 TENSION, WIDER: t/1076 8/8 Windows repeat 3 is the AC, not
# a result (1537 FAIL ran 2 of 8). Route (a) flip made safe like
# Linux (raw refuses cleanly) meets it as written. Route (b) full
# registration restore makes raw encode and reds t/1076 test 3
# AND the t/1078 bystander witness; Robin must state the route
# and get Ryan's ruling before re-pinning either witness, never
# silent weakening. Windows ARM64: left unrestarted/quarantined
# per Michael 20 Dec 2026, Peter to re-verify; named, never a
# pass here.
#
# DECODE DEFECT (found by cells 22/29/30, Linux too): after the
# flip every JSON::XS decoder in the bystander - cached, fresh,
# stored, raw - decodes true/false as undef, silently nulling
# booleans in ordinary config/state reads, clean numbers and
# text standing. Route (a) "flip safe like Linux" is therefore
# NOT sufficient as Linux stands: a lawful fix must restore
# boolean decode as well as safe construction, or the house
# roads must not lose booleans. Cells 22, 29 and 30 red on Linux
# on master for this reason, not a fixture fault.
#
# DECODE MATRIX (Maya delta, structural not patches). Every
# decode road x cache state x flip count, staged or named
# unreachable in code. Roads in lib: house json_decode and
# json_decode_state (one lexical lazy decoder, JSON.pm
# _json_decoder), json_canonical_boolean and
# json_normalize_booleans (one lexical boolean pair through
# that decoder), json_decode_stored and
# json_decode_stored_state (bare JSON::XS->new per call), raw
# JSON::XS (the caller's own object). No other decode road
# stands in JSON.pm; Menu/Runner fresh seats are encode seats
# named before, macOS/CLI, not decode.
#   house/state: cached-before 31, lazy-first 29, cached
#     through second 26, lazy after second 36, cloned-cache
#     inner 37 / outer 38, lazy inner 39 / outer 40.
#     Fresh-after and before-built are not distinct states:
#     the lexical cache is the only object, no constructor is
#     exported, so before-built IS cached-before and a fresh
#     build after IS lazy-first.
#   canonical/normalize: cached-before 32, lazy-first 30,
#     cached through second 26, lazy after second 36, cloned
#     inner 37 / outer 38, lazy inner 39 / outer 40. Same
#     lexical collapse as house.
#   stored/stored_state: fresh per call always, so cached and
#     before-built are unreachable in code; first flip 22/35,
#     second 26, lazy-process second 36, inner/outer 37-40.
#   raw: before-built 33, fresh-after 34, second fresh and
#     built-between-flips 26, fresh after second 36, cloned
#     before-built plus fresh inner/outer 37/38, fresh lazy
#     inner/outer 39/40. Cached-before IS the caller's
#     before-built object; lazy-first IS fresh-after.
# Every decode judges booleans as blessed, distinct, true and
# false (undef, 1/0 and strings red), label flagged cafe, n,
# and re-encodes byte-exact through the house; a raw re-encode
# may lawfully refuse allow_blessed on route (a) or encode
# exact on route (b), never any other death.
#
# PRODUCT RAW AUDIT (776 re-pin ruling): every raw JSON::XS
# encode seat in lib/bin/share outside JSON.pm house salvage:
# System::Menu _json_command (click_stay true/false always,
# public menu API and worker respawn - REACHABLE, cell 41),
# Runtime::Result _set_channel encode_json (public set_current/
# set_last_result hash, hook code can carry decoded booleans -
# REACHABLE, cell 42), SkillManager package.json private=>true
# (skill install in a process that ran routines - REACHABLE,
# cell 43), SkillDispatcher bookmarks (skill string + filename
# strings only, _skill_bookmark_entries sort keys - boolean-free
# in code), SystemMenu::Runner items (items_for_platform !ref
# name/icon/label/status + numeric counts only - boolean-free).
# That ENCODE enumeration is whole: outside JSON.pm the five
# seats above are every raw JSON::XS encode in lib/bin/share,
# no bin seat, DataHelper routes house, no serializer seat.
# DECODE seats, named whole so none hides: OpenFileJavaSource
# decode_json only (CLI HTTP payload, eval), System::Menu:366
# fresh JSON::XS->new->utf8->decode of helper event lines,
# Result decode_json (current/last, judged cell 42 round trip),
# SkillDispatcher decode_json (config/payload, eval),
# SkillManager decode_json (package/config, eval),
# _dashboard-core decode only in fresh CLI children. A raw
# decode after a flip must not null booleans either (cells
# 33/34 raw fresh and before-built judge that road; these
# callers add no new decoder shape). Config/SystemMenu
# is_bool roads are cell 44. Clean refusal is for
# direct third-party raw use (t/1078); our product must succeed.
#
# No Windows skip, no retry, no sleep masking: each child gets
# one run and a hard bound, and a hang reds as a hang.
#
# HOW TO USE: prove -Iblib/lib -Iblib/arch t/1280-issue776-nested-clone-crash.t

use strict;
use warnings;

use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use IPC::Open3 qw(open3);
use POSIX qw(WNOHANG);
use Symbol qw(gensym);
use Test::More;

plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

my $root = tempdir( CLEANUP => 1 );

# The child program. One program, shape named in argv, so the
# shapes differ only in the named step. JSON is required at run
# time only for the shapes that name it: a shape that says no
# JSON loaded must truly never load it (the engine's encoder
# repair is guarded on JSON::XS::bootstrap standing).
my $child = File::Spec->catfile( $root, 'child.pl' );
{
    open my $fh, '>', $child or die $!;
    print {$fh} <<'CHILD';
use strict;
use warnings;
use File::Spec;
use Scalar::Util qw(blessed refaddr);
my ( $shape, $dir ) = @ARGV;
sub mark {
    my ( $name, $value ) = @_;
    my $p = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $p or die "$p: $!";
    print {$fh} ( $value // '1' );
    close $fh or die $!;
}
use Developer::Dashboard::GoRoutine qw(go wait_all channel);
my $bool;
my $falseb;
my $raw;
my ( $canon_t, $canon_f );
my $cafe = "caf\x{e9}";
utf8::upgrade($cafe);
my $pretty_bool = "{\n   \"a\" : \"caf\xc3\xa9\",\n   \"f\" : false,\n   \"t\" : true,\n   \"z\" : 1\n}\n";
my $compact_bool = '{"a":"caf' . "\xc3\xa9" . '","f":false,"t":true,"z":1}';
my $clean_pretty = "{\n   \"label\" : \"caf\xc3\xa9\",\n   \"n\" : 1\n}\n";
my $clean_compact = '{"label":"caf' . "\xc3\xa9" . '","n":1}';
sub bool_payload { return { z => 1, a => $cafe, f => $falseb, t => $bool } }
sub exact_bytes {
    my ( $what, $got, $want ) = @_;
    die "$what undef\n" if !defined $got;
    die "$what flagged character string, not bytes\n" if utf8::is_utf8($got);
    die "$what bytes " . unpack( 'H*', $got ) . " want " . unpack( 'H*', $want ) . "\n"
      if $got ne $want;
}
sub raw_bool_judge {
    my ( $enc, $value, $want ) = @_;
    my $out = eval { $enc->encode($value) };
    my $err = $@;
    if ( defined $out ) { exact_bytes( 'raw boolean', $out, $want ); return 'raw-encodes'; }
    die "raw death is not the allow_blessed refusal: $err\n"
      if $err !~ /neither allow_blessed(?:, convert_blessed)? nor allow_tags/;
    return 'raw-refuses';
}
my $decode_payload = '{"f":false,"label":"caf' . "\xc3\xa9" . '","n":1,"t":true}';
sub decoded_judge {
    my ( $what, $v ) = @_;
    die "$what not a hash\n" if ref $v ne 'HASH';
    die "$what n\n" if !defined $v->{n} || ref $v->{n} || $v->{n} != 1;
    die "$what label not flagged cafe\n"
      if !defined $v->{label} || $v->{label} ne $cafe || !utf8::is_utf8( $v->{label} );
    die "$what booleans undef, plain or wrong\n"
      if !blessed $v->{t} || !blessed $v->{f} || !$v->{t} || $v->{f}
      || refaddr( $v->{t} ) == refaddr( $v->{f} );
    return $v;
}
sub decode_reencode {
    my ( $what, $v ) = @_;
    decoded_judge( $what, $v );
    exact_bytes( "$what house re-encode",
        json_encode( { z => 1, a => $cafe, f => $v->{f}, t => $v->{t} } ), $pretty_bool );
    return $v;
}
sub canonical_judge {
    my ($what) = @_;
    my $t = json_canonical_boolean(1);
    my $f = json_canonical_boolean(0);
    die "$what canonical undef/plain/wrong\n" if !blessed $t || !blessed $f || !$t || $f;
    die "$what canonical not the cached pair\n"
      if refaddr($t) != refaddr( json_canonical_boolean(1) )
      || refaddr($f) != refaddr( json_canonical_boolean(0) );
    exact_bytes( "$what canonical house",
        json_encode( { z => 1, a => $cafe, f => $f, t => $t } ), $pretty_bool );
    my $norm = json_normalize_booleans( { t => $t, f => $f, n => 1 } );
    die "$what normalize booleans\n" if !blessed $norm->{t} || !blessed $norm->{f} || !$norm->{t} || $norm->{f};
    exact_bytes( "$what normalize house",
        json_encode( { z => 1, a => $cafe, f => $norm->{f}, t => $norm->{t} } ), $pretty_bool );
}
sub decode_all_roads {
    # House, canonical, stored, stored_state and fresh raw in
    # whatever interpreter calls this, markers naming each road
    # so a death or null names its seat. A cloned before-built
    # raw object rides in $raw where the shape staged one.
    my ($where) = @_;
    decode_reencode( "$where house", json_decode($decode_payload) );
    decode_reencode( "$where state", json_decode_state($decode_payload) );
    mark("$where-decode-house");
    canonical_judge("$where");
    mark("$where-decode-canonical");
    decode_reencode( "$where stored", json_decode_stored($decode_payload) );
    decode_reencode( "$where stored state", json_decode_stored_state($decode_payload) );
    mark("$where-decode-stored");
    require JSON::XS;
    my $fresh = JSON::XS->new->utf8->canonical;
    my $v = decode_reencode( "$where raw fresh", $fresh->decode($decode_payload) );
    raw_bool_judge( $fresh, { flag => $v->{t} }, '{"flag":true}' );
    if ($raw) {
        my $b = decode_reencode( "$where raw before-built", $raw->decode($decode_payload) );
        raw_bool_judge( $raw, { flag => $b->{t} }, '{"flag":true}' );
    }
    mark("$where-decode-raw");
}
sub second_nest {
    channel( slot => 'i776inner2', 1 );
    channel( slot => 'i776outer2', 1 );
    go sub {
        mark('outer2-ran');
        go sub { mark('inner2-ran'); channel( send => 'i776inner2', 'inner2-ran' ) };
        my $i = channel( receive => 'i776inner2' );
        channel( send => 'i776outer2', $i );
    };
    my $note2 = channel( receive => 'i776outer2' );
    die "wrong second value $note2\n" if $note2 ne 'inner2-ran';
    mark( 'received2', $note2 );
    wait_all(); mark('waited2');
}
if ( $shape =~ /json|bool|full/ ) {
    require Developer::Dashboard::JSON;
    Developer::Dashboard::JSON->import(qw(json_encode json_decode json_decode_state json_encode_stored json_decode_stored json_decode_stored_state json_encode_with_options json_canonical_boolean json_normalize_booleans));
    mark('json-loaded');
}
if ( $shape =~ /bool|full/ ) {
    my $d = json_decode('{"flag":true,"off":false}');
    $bool = $d->{flag}; $falseb = $d->{off};
    exact_bytes( 'house before', json_encode( bool_payload() ), $pretty_bool );
    mark('bool-before');
}
if ( $shape eq 'json-uncached-flag' ) {
    # Decoder only: json_encode has never run in this process, so
    # its lexical encoder stands uncached as far as any caller can
    # stage it (module load constructs nothing; only json_encode
    # fills the cache, JSON.pm). The first encode comes after.
    my $d = json_decode('{"flag":true,"off":false}');
    $bool = $d->{flag}; $falseb = $d->{off};
    mark('flag-decoded');
}
if ( $shape =~ /raw-before/ ) {
    require JSON::XS;
    $raw = JSON::XS->new->utf8->canonical;
    mark('raw-built');
}
if ( $shape eq 'bool-decode-cached-canonical' || $shape eq 'bool-second-nest'
    || $shape eq 'bool-inner-decode' || $shape eq 'bool-outer-decode' ) {
    $canon_t = json_canonical_boolean(1);
    $canon_f = json_canonical_boolean(0);
    canonical_judge('before');
    mark('canonical-before');
}
if ( $shape eq 'bool-inner-decode' || $shape eq 'bool-outer-decode' ) {
    require JSON::XS;
    $raw = JSON::XS->new->utf8->canonical;
    mark('raw-built');
}
mark('start');
if ( $shape =~ /-prior\z/ ) {
    go sub { mark('prior-ran') };
    wait_all();
    mark('prior-waited');
}

if ( $shape eq 'err-json' ) {
    # Q PR779, judged true narrower: the zero-statics call under
    # the registry mutex must not run user code. G_EVAL clears $@
    # at entry, so a standing blessed exception whose DESTROY
    # touches channel/go deadlocks on pthread (staged: hang) and
    # silently loses $@ even where the mutex is recursive
    # (Windows). Contract: spawn completes, $@ is the same object
    # exactly, statics still zeroed (fresh construction works).
    # Moving the zero after unlock is refused: it reopens the
    # non-zero statics window. No-JSON control probed: $@ stands.
    for my $round ( 1, 2 ) {
        $@ = bless { id => "keep776-$round" }, 'I776Err';
        go sub { mark("err-ran-$round") };
        my $e = $@;
        die "round $round err lost or replaced\n"
          if ref $e ne 'I776Err' || $e->{id} ne "keep776-$round";
        mark("err-preserved-$round");
        $@ = '';
        wait_all();
    }
    require JSON::XS;
    my $fresh = JSON::XS->new->utf8->canonical;
    exact_bytes( 'fresh after err spawns', $fresh->encode( { n => 1, label => $cafe } ), $clean_compact );
    mark('encoded-after');
    mark('waited');
}
elsif ( $shape eq 'plain' || $shape eq 'plain-bool' ) {
    go sub { mark('outer-ran') };
    mark('spawned');
    wait_all();
    mark('waited');
}
elsif ( $shape eq 'channels' ) {
    channel( slot => 'i776a', 1 );
    go sub { mark('outer-ran'); channel( send => 'i776a', 'plain-value' ); mark('outer-sent') };
    my $v = channel( receive => 'i776a' );
    die "wrong value $v\n" if $v ne 'plain-value';
    mark( 'received', $v );
    wait_all();
    mark('waited');
}
elsif ( $shape eq 'nested-bare' ) {
    go sub {
        mark('outer-ran');
        go sub { mark('inner-ran') };
        mark('outer-spawned-inner');
    };
    mark('spawned');
    wait_all();
    mark('waited');
}
elsif ( $shape =~ /-(inner|outer)-(fresh|decode|decode-lazy)\z/ ) {
    # Fresh construction inside a routine, not main only: the
    # inner routine, or the outer after it spawned the inner.
    # A native death there takes this child, markers missing, so
    # the cell reds cleanly; a wedge reds as HANG.
    channel( slot => 'i776inner', 1 );
    channel( slot => 'i776outer', 1 );
    mark('slots');
    my $where = $shape =~ /-inner-/ ? 'inner' : 'outer';
    my $decoding = $shape =~ /decode/;
    go sub {
        mark('outer-ran');
        go sub {
            mark('inner-ran');
            if ( $where eq 'inner' && $decoding ) {
                decode_all_roads('inner');
                mark('inner-decode-ok');
            }
            elsif ( $where eq 'inner' ) {
                require JSON::XS;
                my $e = JSON::XS->new->utf8->canonical;
                exact_bytes( 'inner raw clean', $e->encode( { n => 1, label => $cafe } ), $clean_compact );
                exact_bytes( 'inner stored', json_encode_stored( bool_payload() ), $pretty_bool );
                mark('inner-fresh-ok');
            }
            channel( send => 'i776inner', 'inner-ran' ); mark('inner-sent');
        };
        mark('outer-spawned-inner');
        my $inner = channel( receive => 'i776inner' );
        mark( 'outer-received', $inner );
        if ( $where eq 'outer' && $decoding ) {
            decode_all_roads('outer');
            mark('outer-decode-ok');
        }
        elsif ( $where eq 'outer' ) {
            require JSON::XS;
            my $e = JSON::XS->new->utf8->canonical;
            exact_bytes( 'outer raw clean', $e->encode( { n => 1, label => $cafe } ), $clean_compact );
            exact_bytes( 'outer stored', json_encode_stored( bool_payload() ), $pretty_bool );
            mark('outer-fresh-ok');
        }
        channel( send => 'i776outer', $inner );
        mark('outer-sent');
    };
    mark('spawned');
    my $note = channel( receive => 'i776outer' );
    die "wrong nested value $note\n" if $note ne 'inner-ran';
    mark( 'received', $note );
    wait_all(); mark('waited');
}
else {
    # Every remaining shape is the t/1076 topology exactly:
    # two slots, a routine that spawns a nested routine, the
    # inner send, the outer receive and re-send, the main
    # receive. Shapes differ only in what was loaded or encoded
    # before, whether wait_all runs, and what runs after.
    channel( slot => 'i776inner', 1 );
    channel( slot => 'i776outer', 1 );
    mark('slots');
    go sub {
        mark('outer-ran');
        go sub { mark('inner-ran'); channel( send => 'i776inner', 'inner-ran' ); mark('inner-sent') };
        mark('outer-spawned-inner');
        my $inner = channel( receive => 'i776inner' );
        mark( 'outer-received', $inner );
        channel( send => 'i776outer', $inner );
        mark('outer-sent');
    };
    mark('spawned');
    my $note = channel( receive => 'i776outer' );
    die "wrong nested value $note\n" if $note ne 'inner-ran';
    mark( 'received', $note );
    if ( $shape ne 'full-nowait' ) { wait_all(); mark('waited'); }
}
if ( $shape eq 'full' || $shape eq 'full-nowait' || $shape eq 'plain-bool' ) {
    require JSON::XS;
    $raw = JSON::XS->new->utf8->canonical;
    mark('raw-built');
    mark('raw-encoding');
    mark( 'raw-witness', raw_bool_judge( $raw, { flag => $bool }, '{"flag":true}' ) );
    exact_bytes( 'house after', json_encode( bool_payload() ), $pretty_bool );
    mark('encoded-after');
}
elsif ( $shape eq 'bool-house-only' ) {
    # The product question, unjudged in build 1531 because the
    # raw witness died first: house json_encode alone after a
    # bystander flip. Its encoder is the one cached by the
    # boolean-before encode, and its salvage retry stands behind
    # a refusal - but a native death in the primary encode would
    # take the process, retry and all.
    mark('house-encoding');
    exact_bytes( 'house only', json_encode( bool_payload() ), $pretty_bool );
    mark('encoded-after');
    exact_bytes( 'house clean', json_encode( { n => 1, label => $cafe } ), $clean_pretty );
    mark('clean-after');
}
elsif ( $shape =~ /\Abool-raw-/ ) {
    # One axis at a time off the dying full shape, and the whole
    # factorial, because t/1078 lived differing on three axes at
    # once: encoder built before any routine, the bare boolean
    # rather than a hash carrying it, and a plain spawn (with its
    # repair) before the nested one. Survival is the assertion;
    # whether the raw encode encodes or refuses is recorded in
    # the witness marker, never asserted, because a lawful fix
    # may leave either. Markers split construction from encode.
    if ( !$raw ) {
        require JSON::XS;
        $raw = JSON::XS->new->utf8->canonical;
        mark('raw-built');
    }
    mark('raw-encoding');
    if ( $shape eq 'bool-raw-after-clean' ) {
        exact_bytes( 'raw clean', $raw->encode( { n => 1, label => $cafe } ), $clean_compact );
        mark( 'raw-witness', 'clean-encodes' );
    }
    else {
        my $bare = $shape =~ /-bare(?:-prior)?\z/;
        mark( 'raw-witness',
            raw_bool_judge( $raw, $bare ? $bool : { flag => $bool },
                $bare ? 'true' : '{"flag":true}' ) );
    }
}
elsif ( $shape =~ /\Ajson-uncached-/ ) {
    mark('house-encoding');
    if ( $shape eq 'json-uncached-flag' ) {
        exact_bytes( 'uncached house', json_encode( bool_payload() ), $pretty_bool );
    }
    else {
        # No decode, no encode, no encoder or decoder object of
        # any kind before the flip; the first house encode is clean.
        exact_bytes( 'uncached clean', json_encode( { n => 1, label => $cafe } ), $clean_pretty );
    }
    mark('encoded-after');
}
elsif ( $shape =~ /\Abool-fresh-/ ) {
    # House roads that build a FRESH JSON::XS object on every call,
    # cache or no cache: stored encode, stored decode, and the
    # options encoder. A fix that only pre-caches json_encode
    # leaves every one of these dying after a flip.
    mark('fresh-calling');
    if ( $shape eq 'bool-fresh-stored' ) {
        exact_bytes( 'stored', json_encode_stored( bool_payload() ), $pretty_bool );
    }
    elsif ( $shape eq 'bool-fresh-decode-stored' ) {
        my $v = json_decode_stored( '{"f":false,"label":"caf' . "\xc3\xa9" . '","n":1,"t":true}' );
        die "stored decode n\n" if $v->{n} != 1;
        die "stored decode label not flagged cafe\n"
          if $v->{label} ne $cafe || !utf8::is_utf8( $v->{label} );
        die "stored decode booleans undef or wrong\n" if !$v->{t} || $v->{f} || !ref $v->{t} || !ref $v->{f};
    }
    else {
        exact_bytes( 'options utf8', json_encode_with_options( bool_payload(), utf8 => 1 ), $compact_bool );
        exact_bytes( 'options ascii', json_encode_with_options( bool_payload(), ascii => 1 ),
            '{"a":"caf\\u00e9","f":false,"t":true,"z":1}' );
        exact_bytes( 'options pretty', json_encode_with_options( bool_payload(), pretty => 1, utf8 => 1 ), $pretty_bool );
    }
    mark('encoded-after');
}
elsif ( $shape =~ /\Abool-step-/ ) {
    # Construction sub-steps: bare new, then the utf8 setter. The
    # full chain with canonical is the dying cell 7 already.
    require JSON::XS;
    my $e = JSON::XS->new;
    mark('step-new');
    if ( $shape eq 'bool-step-utf8' ) {
        $e = $e->utf8; mark('step-utf8');
        exact_bytes( 'step utf8', $e->encode( [ $cafe, 1 ] ), '["caf' . "\xc3\xa9" . '",1]' );
    }
    else {
        # Bare new has no utf8 setting: its output is a character
        # string, judged exact as text, never as bytes.
        my $out = $e->encode( [ 1, 'x' ] );
        die "step new wrong: $out\n" if $out ne '[1,"x"]';
    }
    mark('encoded-after');
}
elsif ( $shape eq 'bool-second-nest' ) {
    # A one-shot re-register/cache fix greens the first fresh
    # construction; the second nested spawn re-flips the
    # bystander and fresh construction must live again.
    require JSON::XS;
    my $e1 = JSON::XS->new->utf8->canonical;
    exact_bytes( 'first fresh', $e1->encode( { n => 1, label => $cafe } ), $clean_compact );
    exact_bytes( 'first stored', json_encode_stored( bool_payload() ), $pretty_bool );
    decode_reencode( 'first house decode', json_decode($decode_payload) );
    mark('first-fresh-ok');
    second_nest();
    my $e2 = JSON::XS->new->utf8->canonical;
    mark('second-raw-built');
    exact_bytes( 'second fresh', $e2->encode( { n => 1, label => $cafe } ), $clean_compact );
    mark( 'raw-witness', raw_bool_judge( $e2, { flag => $bool }, '{"flag":true}' ) );
    exact_bytes( 'second stored', json_encode_stored( bool_payload() ), $pretty_bool );
    exact_bytes( 'second house', json_encode( bool_payload() ), $pretty_bool );
    # Decode after the SECOND flip, every road: house and
    # canonical caches carried through both flips, stored fresh,
    # raw fresh ($e2) and built between the flips ($e1). A
    # one-shot boolean repair nulls again here.
    decode_reencode( 'second house decode', json_decode($decode_payload) );
    decode_reencode( 'second state decode', json_decode_state($decode_payload) );
    mark('second-decode-house');
    canonical_judge('second');
    die "canonical pair replaced across flips\n"
      if refaddr( json_canonical_boolean(1) ) != refaddr($canon_t);
    mark('second-decode-canonical');
    decode_reencode( 'second stored decode', json_decode_stored($decode_payload) );
    decode_reencode( 'second stored state', json_decode_stored_state($decode_payload) );
    mark('second-decode-stored');
    my $rf = decode_reencode( 'second raw fresh decode', $e2->decode($decode_payload) );
    raw_bool_judge( $e2, { flag => $rf->{t} }, '{"flag":true}' );
    my $rb = decode_reencode( 'second raw between decode', $e1->decode($decode_payload) );
    raw_bool_judge( $e1, { flag => $rb->{t} }, '{"flag":true}' );
    mark('second-decode-raw');
    mark('encoded-after');
}
elsif ( $shape eq 'json-decode-first' ) {
    # No JSON object before the flip; the first json_decode fills
    # the lazy decoder cache (JSON.pm _json_decoder) after it.
    # Stored decode is a bare new, not this road or cache.
    mark('decoding');
    my $v = json_decode( '{"f":false,"label":"caf' . "\xc3\xa9" . '","n":1,"t":true}' );
    die "decode n\n" if $v->{n} != 1;
    die "decode label not flagged cafe\n" if $v->{label} ne $cafe || !utf8::is_utf8( $v->{label} );
    die "decode booleans undef or wrong\n" if !$v->{t} || $v->{f} || !ref $v->{t} || !ref $v->{f};
    $bool = $v->{t}; $falseb = $v->{f};
    exact_bytes( 'house after first decode', json_encode( bool_payload() ), $pretty_bool );
    mark('encoded-after');
}
elsif ( $shape eq 'json-canonical-first' ) {
    # json_canonical_boolean as the first JSON call after the
    # flip: it builds the lazy decoder and decodes true/false.
    mark('canonical-calling');
    $bool = json_canonical_boolean(1);
    $falseb = json_canonical_boolean(0);
    die "canonical truth\n" if !$bool || $falseb;
    exact_bytes( 'canonical house', json_encode( bool_payload() ), $pretty_bool );
    exact_bytes( 'canonical stored', json_encode_stored( bool_payload() ), $pretty_bool );
    mark('encoded-after');
}
elsif ( $shape eq 'bool-decode-cached-house' ) {
    # The common road: config decoded before the nest, so the
    # lexical decoder stands cached, config again after. A fix
    # rebuilding only lazy/fresh decoders nulls booleans here.
    mark('decoding');
    decode_reencode( 'cached house', json_decode($decode_payload) );
    decode_reencode( 'cached state', json_decode_state($decode_payload) );
    mark('encoded-after');
}
elsif ( $shape eq 'bool-decode-cached-canonical' ) {
    mark('canonical-calling');
    canonical_judge('cached');
    die "canonical pair replaced across the flip\n"
      if refaddr( json_canonical_boolean(1) ) != refaddr($canon_t)
      || refaddr( json_canonical_boolean(0) ) != refaddr($canon_f);
    mark('encoded-after');
}
elsif ( $shape eq 'bool-decode-raw-before' || $shape eq 'bool-decode-raw-fresh' ) {
    if ( !$raw ) { require JSON::XS; $raw = JSON::XS->new->utf8->canonical; mark('raw-built'); }
    mark('decoding');
    my $v = decode_reencode( 'raw decode', $raw->decode($decode_payload) );
    mark( 'raw-witness', raw_bool_judge( $raw, { flag => $v->{t} }, '{"flag":true}' ) );
    my $bare_t = $raw->decode('true');
    my $bare_f = $raw->decode('false');
    die "raw bare booleans undef/plain/wrong\n"
      if !blessed $bare_t || !blessed $bare_f || !$bare_t || $bare_f;
    mark('encoded-after');
}
elsif ( $shape eq 'bool-decode-stored-state' ) {
    mark('decoding');
    decode_reencode( 'stored state', json_decode_stored_state($decode_payload) );
    mark('encoded-after');
}
elsif ( $shape eq 'json-second-lazy' ) {
    # No JSON object of any kind before either nested spawn:
    # every lazy cache and fresh object is first built after the
    # second flip.
    second_nest();
    mark('decoding');
    decode_all_roads('second-lazy');
    mark('encoded-after');
}

elsif ( $shape eq 'bool-product-menu' ) {
    # Real _build_item wire (click_stay booleans) through real
    # _json_command; only the native sink is captured, so no
    # helper is needed and the encode road is whole.
    require Developer::Dashboard::System::Menu;
    my $captured;
    no warnings 'redefine';
    *Developer::Dashboard::System::Menu::_command_json = sub { $captured = $_[0]; 1 };
    my $menu = Developer::Dashboard::System::Menu::menu();
    my ( %seen, %items, @wire );
    for my $spec ( { name => 'A', icon => $cafe, click_stay => 1 },
                   { name => 'B', icon => 'x', click_stay => 0 } ) {
        my ( $item, $native ) = $menu->_build_item( $spec, undef, \%seen, \%items, 0 );
        push @wire, $native;
    }
    mark('product-calling');
    Developer::Dashboard::System::Menu::_json_command( { op => 'run', items => \@wire } );
    exact_bytes( 'menu wire', $captured,
        '{"items":[{"click_stay":true,"icon":"caf' . "\xc3\xa9"
        . '","name":"A"},{"click_stay":false,"icon":"x","name":"B"}],"op":"run"}' );
    mark('encoded-after');
}
elsif ( $shape eq 'bool-product-result' ) {
    require Developer::Dashboard::Runtime::Result;
    mark('product-calling');
    my $data = { hook => { flag => $bool, off => $falseb, label => $cafe, exit_code => 0 } };
    Developer::Dashboard::Runtime::Result::set_current($data);
    my $back = Developer::Dashboard::Runtime::Result::current();
    die "result booleans null/plain/wrong\n"
      if !blessed $back->{hook}{flag} || !blessed $back->{hook}{off}
      || !$back->{hook}{flag} || $back->{hook}{off}
      || $back->{hook}{label} ne $cafe || $back->{hook}{exit_code} != 0;
    die "result env null\n" if ( $ENV{RESULT} // '' ) =~ /null/;
    # File-backed channel and LAST_RESULT, same road.
    Developer::Dashboard::Runtime::Result::set_last_result( $data->{hook}, max_inline_bytes => 1 );
    my $last = Developer::Dashboard::Runtime::Result::last_result();
    die "last result booleans\n"
      if !blessed $last->{flag} || !blessed $last->{off}
      || !$last->{flag} || $last->{off}
      || refaddr( $last->{flag} ) == refaddr( $last->{off} )
      || ( $last->{label} // q{} ) ne $cafe || ( $last->{exit_code} // -1 ) != 0;
    mark('encoded-after');
}
elsif ( $shape eq 'bool-product-skillmanager' ) {
    # Real _install_skill_package_json to the npm boundary:
    # only the streaming command is stubbed, and it judges the
    # workspace package.json the product just wrote.
    require Developer::Dashboard::SkillManager;
    require File::Path;
    my $home = File::Spec->catdir( $dir, 'home' );
    my $skill = File::Spec->catdir( $dir, 'skill' );
    File::Path::make_path($home); File::Path::make_path($skill);
    open my $pf, '>', File::Spec->catfile( $skill, 'package.json' ) or die $!;
    print {$pf} '{"dependencies":{"left-pad":"1.0.0"}}'; close $pf;
    my $paths = bless { home => $home }, 'I776Paths';
    my $written;
    no warnings 'redefine';
    *Developer::Dashboard::SkillManager::_run_streaming_command = sub {
        my ( $self, %a ) = @_;
        open my $fh, '<:raw', File::Spec->catfile( $a{cwd}, 'package.json' ) or die $!;
        local $/; $written = <$fh>; close $fh;
        return { stdout => '', stderr => '', exit => 0, timed_out => 0 };
    };
    my $mgr = bless { paths => $paths }, 'Developer::Dashboard::SkillManager';
    mark('product-calling');
    my $r = $mgr->_install_skill_package_json($skill);
    die "install error $r->{error}\n" if $r->{error} || !$r->{success};
    # encode_json promised no key order; judge whole content:
    # private true literal, never null, and decoded exact.
    die "workspace package.json: $written\n"
      if !defined $written || $written !~ /"private"\s*:\s*true/ || $written =~ /null/;
    my $d = json_decode($written);
    die "workspace decoded\n" if $d->{name} ne 'developer-dashboard-skill-runtime'
      || $d->{version} ne '1.0.0' || !blessed $d->{private} || !$d->{private}
      || keys %$d != 3;
    mark('encoded-after');
}
elsif ( $shape eq 'bool-product-isbool' ) {
    # is_bool product roads after the flip (Maya delta). Nobody
    # has shown JSON::XS::is_bool in the zeroed state; the
    # encoder boolean test already proved raw-static. If is_bool
    # reads that static, "disable": false is a bare ref and
    # reads DISABLED (DD-813 shape), an api tombstone false
    # hides the key, and SystemMenu refuses lawful true/false.
    # Product must succeed; mechanism open (house is_bool or
    # normalize if XS fails), outcome judged only. Values are
    # decoded AFTER the flip through json_decode_stored, the
    # road Config actually loads config by, plus the booleans
    # decoded before the flip and standing in memory.
    require Developer::Dashboard::Config;
    require Developer::Dashboard::SystemMenu;
    mark('product-calling');
    my $d = json_decode_stored('{"t":true,"f":false}');
    my $cfg = bless {}, 'Developer::Dashboard::Config';
    for my $pair ( [ 'after', $d->{t}, $d->{f} ], [ 'before', $bool, $falseb ] ) {
        my ( $when, $t, $f ) = @$pair;
        die "$when disable false reads disabled\n" if $cfg->_collector_disable_flag($f) != 0;
        die "$when disable true not 1\n"           if $cfg->_collector_disable_flag($t) != 1;
        die "$when api disabled false tombstone\n"
          if $cfg->_api_key_disabled_flag( { disabled => $f } ) != 0;
        die "$when api _disabled false tombstone\n"
          if $cfg->_api_key_disabled_flag( { _disabled => $f } ) != 0;
        die "$when api disabled true not 1\n"
          if $cfg->_api_key_disabled_flag( { disabled => $t } ) != 1;
    }
    # Opposite controls: validation/unwrapping not dropped.
    die "plain ref disable\n" if $cfg->_collector_disable_flag( {} ) != 1;
    die "plain ref api\n"     if $cfg->_api_key_disabled_flag( { disabled => [] } ) != 1;
    die "plain scalars\n"     if $cfg->_collector_disable_flag(0) != 0
      || $cfg->_collector_disable_flag(1) != 1
      || $cfg->_collector_disable_flag('false') != 0;
    mark('config-flags-ok');
    my $win = Developer::Dashboard::SystemMenu->items_for_platform(
        platform => 'windows',
        config   => { indicators => [
            { name => 'on',  indicator => { windows => $d->{t}, macos => $d->{f} } },
            { name => 'off', indicator => { windows => $d->{f} } } ] },
        indicators => [ { name => 'on', icon => 'i' }, { name => 'off', icon => 'j' } ] );
    die "windows items not exactly on/i\n"
      if @$win != 1 || $win->[0]{name} ne 'on' || $win->[0]{icon} ne 'i';
    my $mac = Developer::Dashboard::SystemMenu->items_for_platform(
        platform => 'macos',
        config   => { collectors => [
            { name => 'on',  indicator => { macmenu => $d->{t}, icon => 'i' } },
            { name => 'pre', indicator => { macmenu => $bool,   icon => 'k' } },
            { name => 'off', indicator => { macmenu => $d->{f} } } ] },
        indicators => [] );
    die "macos menu not exactly on,pre\n"
      if @$mac != 1 || join( ',', map { $_->{name} } @{ $mac->[0]{menu} } ) ne 'on,pre';
    my $bad = eval {
        Developer::Dashboard::SystemMenu->items_for_platform(
            platform => 'windows',
            config => { indicators => [ { name => 'x', indicator => { windows => {} } } ] },
            indicators => [] ); 1 };
    die "non-boolean selector accepted\n" if $bad || $@ !~ /boolean/;
    mark('encoded-after');
}
mark('done');
package I776Err; sub DESTROY { main::channel( slot => 'i776errd-' . ( $_[0]->{id} // 'clone' ) . '-' . $$, 1 ); }
package I776Paths; sub home { $_[0]->{home} } sub home_runtime_root { $_[0]->{home} }
CHILD
    close $fh or die $!;
}

sub run_shape {
    my ($shape) = @_;
    my $dir = File::Spec->catdir( $root, $shape );
    make_path($dir);
    my $out = File::Spec->catfile( $dir, 'stdout.txt' );
    my $err = File::Spec->catfile( $dir, 'stderr.txt' );
    open my $ofh, '>', $out or die $!;
    open my $efh, '>', $err or die $!;
    # Descriptor duplication, not bare handles: open3 would
    # make undrained pipes of those, leaving the files empty
    # and blocking a chatty child once a pipe buffer fills.
    my $pid = open3( my $in, q{>&} . fileno($ofh), q{>&} . fileno($efh),
        $^X, ( map { "-I$_" } grep { !ref && length } @INC ), $child, $shape, $dir );
    close $in;
    my $deadline = time + 60;
    my $status;
    while ( time < $deadline ) {
        my $r = waitpid( $pid, WNOHANG );
        if ( $r == $pid ) { $status = $?; last; }
        select undef, undef, undef, 0.05;
    }
    if ( !defined $status ) {
        kill 9, $pid;
        waitpid( $pid, 0 );
        $status = 'HANG';
    }
    close $ofh;
    close $efh;
    opendir my $dh, $dir or die $!;
    my %marks = map { $_ => 1 } grep { !/^\./ && !/\.txt\z/ } readdir $dh;
    closedir $dh;
    my $stderr = '';
    if ( open my $sfh, '<', $err ) { local $/; $stderr = <$sfh> // ''; }
    my $witness = '';
    if ( open my $wfh, '<', File::Spec->catfile( $dir, 'raw-witness' ) ) { local $/; $witness = <$wfh> // ''; }
    return ( $status, \%marks, $stderr, $witness );
}

my @ladder = (
    [ 'plain',        [qw(start outer-ran spawned waited done)],
      'a plain go routine alone, no JSON loaded' ],
    [ 'channels',     [qw(start outer-ran outer-sent received waited done)],
      'a plain routine with a channel slot, send, receive and wait_all, no JSON' ],
    [ 'nested-bare',  [qw(start outer-ran inner-ran outer-spawned-inner spawned waited done)],
      'a nested spawn alone: no channels, no JSON loaded' ],
    [ 'nested',       [qw(start slots outer-ran inner-ran inner-sent outer-spawned-inner outer-received outer-sent spawned received waited done)],
      'the t/1076 nested channel topology with no JSON loaded at all' ],
    [ 'nested-json',  [qw(json-loaded start slots inner-ran received waited done)],
      'the same topology with the house JSON loaded but no boolean made' ],
    [ 'nested-bool',  [qw(json-loaded bool-before start slots inner-ran received waited done)],
      'a house boolean encoded before the nested spawn, nothing encoded after' ],
    [ 'full',         [qw(json-loaded bool-before start slots inner-ran received waited raw-witness encoded-after done)],
      'the full t/1076 shape: boolean before, nested spawn, house encode after returns JSON true' ],
    [ 'full-nowait',  [qw(bool-before inner-ran received raw-witness encoded-after done)],
      'the full shape without wait_all, so exit-time destruct is judged too' ],
    [ 'plain-bool',   [qw(bool-before outer-ran waited raw-witness encoded-after done)],
      'control: a plain spawn with a boolean before still encodes true after' ],
    # Build 1531 (Windows x64, repeat 3): cells 1-6 and 9 green,
    # 7 and 8 died 3 of 3 after received/waited, before the
    # raw-witness marker, exit 5, stderr empty; t/1078 and t/1007
    # passed whole. Nested clone, channels, loaded encoder,
    # destruct and wait_all live; the death is inside the raw
    # witness step. What follows separates its axes and judges
    # the house road the witness masked.
    [ 'bool-house-only', [qw(bool-before inner-ran received waited house-encoding encoded-after clean-after done)],
      'product road: house json_encode of a boolean after a bystander flip, no raw witness first, returns true' ],
    [ 'bool-raw-after-clean', [qw(bool-before received waited raw-built raw-encoding raw-witness done)],
      'an encoder built after the flip encodes a clean payload' ],
    [ 'bool-raw-before-hash', [qw(bool-before raw-built received waited raw-encoding raw-witness done)],
      'encoder built before any routine, hash carrying the boolean, no prior plain spawn: survives' ],
    [ 'bool-raw-after-bare', [qw(bool-before received waited raw-built raw-encoding raw-witness done)],
      'encoder built after the flip, bare boolean, no prior plain spawn: survives' ],
    [ 'bool-raw-before-bare', [qw(bool-before raw-built received waited raw-encoding raw-witness done)],
      'encoder built before, bare boolean, no prior plain spawn: survives' ],
    [ 'bool-raw-after-hash-prior', [qw(bool-before prior-ran prior-waited received waited raw-built raw-encoding raw-witness done)],
      'the dying shape with one plain spawn and repair before the nested one: survives' ],
    [ 'bool-raw-before-hash-prior', [qw(bool-before raw-built prior-waited received waited raw-encoding raw-witness done)],
      'encoder before, hash, prior plain spawn: survives' ],
    [ 'bool-raw-after-bare-prior', [qw(bool-before prior-waited received waited raw-built raw-encoding raw-witness done)],
      'encoder after, bare boolean, prior plain spawn: survives' ],
    [ 'bool-raw-before-bare-prior', [qw(bool-before raw-built prior-waited received waited raw-encoding raw-witness done)],
      'the t/1078 axes in a child: encoder before, bare boolean, prior plain spawn: survives' ],
    # Build 1535 (Windows repeat 3): house-only cell 10 green, but
    # its encoder was cached before the flip; every encoder built
    # after the flip died before raw-built (clean included, one
    # hang), every before-built survived refusing. Seam: fresh
    # JSON::XS construction in a flipped bystander. These cells
    # judge the product roads that construction stands on.
    [ 'json-uncached-flag', [qw(flag-decoded inner-ran received waited house-encoding encoded-after done)],
      'first house json_encode of the process after the flip, encoder uncached, boolean returns true' ],
    [ 'json-uncached-clean', [qw(json-loaded inner-ran received waited house-encoding encoded-after done)],
      'no JSON object of any kind before the flip, first house encode clean after' ],
    [ 'bool-fresh-stored', [qw(bool-before received waited fresh-calling encoded-after done)],
      'json_encode_stored after the flip: fresh encoder per call, boolean true' ],
    [ 'bool-fresh-decode-stored', [qw(bool-before received waited fresh-calling encoded-after done)],
      'json_decode_stored after the flip: fresh bare new per call, booleans and label exact' ],
    [ 'bool-fresh-options', [qw(bool-before received waited fresh-calling encoded-after done)],
      'json_encode_with_options after the flip: fresh encoder per call, boolean true' ],
    [ 'bool-step-new', [qw(bool-before received waited step-new encoded-after done)],
      'construction sub-step: bare JSON::XS->new after the flip, clean encode' ],
    [ 'bool-step-utf8', [qw(bool-before received waited step-new step-utf8 encoded-after done)],
      'construction sub-step: new then utf8 setter after the flip, non-ASCII byte-exact' ],
    [ 'bool-second-nest', [qw(bool-before canonical-before received waited first-fresh-ok inner2-ran received2 waited2 second-raw-built raw-witness second-decode-house second-decode-canonical second-decode-stored second-decode-raw encoded-after done)],
      'second nested spawn after a first fresh success, fresh construction and stored/house byte-exact again' ],
    [ 'bool-inner-fresh', [qw(bool-before inner-ran inner-fresh-ok received waited done)],
      'fresh construction and stored encode inside the inner routine, byte-exact' ],
    [ 'bool-outer-fresh', [qw(bool-before inner-ran outer-fresh-ok received waited done)],
      'fresh construction and stored encode in the outer after it spawned the inner, byte-exact' ],
    [ 'json-decode-first', [qw(json-loaded inner-ran received waited decoding encoded-after done)],
      'first json_decode of the process after the flip, lazy decoder, label and booleans exact' ],
    [ 'json-canonical-first', [qw(json-loaded inner-ran received waited canonical-calling encoded-after done)],
      'json_canonical_boolean first after the flip through the lazy decoder, true/false byte-exact' ],
    # Decode matrix, see header: cached, raw, stored_state,
    # lazy-second, and inner/outer cloned-cache and lazy.
    [ 'bool-decode-cached-house', [qw(bool-before received waited decoding encoded-after done)],
      'cached house decoder after the flip: config before, nest, config again, booleans not null, re-encode byte-exact' ],
    [ 'bool-decode-cached-canonical', [qw(bool-before canonical-before received waited canonical-calling encoded-after done)],
      'canonical pair cached before the flip: same pair after, normalize and encode byte-exact' ],
    [ 'bool-decode-raw-before', [qw(bool-before raw-built received waited decoding raw-witness encoded-after done)],
      'raw JSON::XS built before any routine decodes true/false after the flip, not null' ],
    [ 'bool-decode-raw-fresh', [qw(bool-before received waited raw-built decoding raw-witness encoded-after done)],
      'raw JSON::XS built after the flip decodes true/false, not null, bare literals too' ],
    [ 'bool-decode-stored-state', [qw(bool-before received waited decoding encoded-after done)],
      'json_decode_stored_state after the flip: booleans not null, re-encode byte-exact' ],
    [ 'json-second-lazy', [qw(json-loaded received waited inner2-ran received2 waited2 decoding second-lazy-decode-house second-lazy-decode-canonical second-lazy-decode-stored second-lazy-decode-raw encoded-after done)],
      'no JSON object before either nest: every decode road first built after the second flip' ],
    [ 'bool-inner-decode', [qw(bool-before canonical-before raw-built inner-ran inner-decode-house inner-decode-canonical inner-decode-stored inner-decode-raw inner-decode-ok received waited done)],
      'every decode road inside the inner routine, cloned caches and before-built raw' ],
    [ 'bool-outer-decode', [qw(bool-before canonical-before raw-built inner-ran outer-decode-house outer-decode-canonical outer-decode-stored outer-decode-raw outer-decode-ok received waited done)],
      'every decode road in the outer after it spawned the inner, cloned caches' ],
    [ 'json-inner-decode-lazy', [qw(json-loaded inner-ran inner-decode-house inner-decode-canonical inner-decode-stored inner-decode-raw inner-decode-ok received waited done)],
      'no JSON object before: every decode road lazy inside the inner routine' ],
    [ 'json-outer-decode-lazy', [qw(json-loaded inner-ran outer-decode-house outer-decode-canonical outer-decode-stored outer-decode-raw outer-decode-ok received waited done)],
      'no JSON object before: every decode road lazy in the outer after spawning the inner' ],
    [ 'bool-product-menu', [qw(bool-before received waited product-calling encoded-after done)],
      'product Menu _json_command after flip: click_stay true/false canonical byte-exact, never refusal' ],
    [ 'bool-product-result', [qw(bool-before received waited product-calling encoded-after done)],
      'product Result set_current/last file-backed after flip: booleans standing, never null or refusal' ],
    [ 'bool-product-skillmanager', [qw(bool-before received waited product-calling encoded-after done)],
      'product SkillManager package.json after flip: private true written, install succeeds' ],
    [ 'bool-product-isbool', [qw(bool-before received waited product-calling config-flags-ok encoded-after done)],
      'is_bool product roads after flip: Config disable/api false and true, SystemMenu boolean/items accepted' ],
    [ 'err-json', [qw(json-loaded start err-ran-1 err-preserved-1 err-ran-2 err-preserved-2 encoded-after waited done)],
      'blessed exception standing in err at spawn: no user code under registry mutex, err same object, fresh construction works' ],
);

plan tests => 45;    # fixed plan: cells 1-45, exact, every leg

for my $cell (@ladder) {
    my ( $shape, $want, $name ) = @$cell;
    my ( $status, $marks, $stderr, $witness ) = run_shape($shape);
    my @missing = grep { !$marks->{$_} } @$want;
    my $ok = $status ne 'HANG' && $status == 0 && !@missing;
    ok( $ok, "776 $shape: $name" )
      or diag "shape=$shape status=$status (exit "
      . ( $status eq 'HANG' ? 'hang' : ( $status >> 8 ) . ' signal ' . ( $status & 127 ) )
      . ") markers=[" . join( ',', sort keys %$marks )
      . "] missing=[" . join( ',', @missing ) . "] witness=$witness stderr=$stderr";
    note "776 $shape witness=$witness" if length $witness;
}

__END__

=head1 NAME

t/1280-issue776-nested-clone-crash.t - child-process ladder for the Windows nested go-routine clone crash

=head1 PURPOSE

Bounds and pins issue 776: on the unfixed master t/1076 died silently on Windows in its nested go-routine spawn (exit 5, no die text, 3 of 3). Each shape runs in its own child process with one closed marker file per stage, so a native crash reds exactly one cell and names the last seat reached instead of killing the suite. The ladder separates a plain spawn, channels, a nested spawn with no JSON loaded, JSON loaded with no boolean, a boolean encoded before with nothing after, and the full t/1076 shape encoding a house boolean true after the nested spawn.

=head1 WHY IT EXISTS

A silent native termination in-process names no seam and leaves every later test unjudged. The engine clones the calling interpreter per plain routine. The shipped contract is zero statics: after a clone the engine calls the XS JSON encoder's CLONE hook, which zeroes that module's process-wide statics, and the boot registration is NOT re-run in any interpreter - house and stored JSON roads salvage booleans themselves, and direct raw blessed-boolean encode after a spawn refuses cleanly and loudly. Origin, in the past: the removed item-93 repair used to re-run the encoder's boot registration in the spawning interpreter only, so the process-wide statics named a retired clone; a bystander interpreter flipped by a nested spawn it did not make then died or hung on fresh encoder construction, and boolean decode silently returned undef. Nested clone, channel crossing, encoder state carried across the clone, and destruct were the distinct candidate seats that only a bounded ladder on the crashing leg could tell apart, and the same ladder now pins the zero-statics contract.

=head1 WHEN TO USE

Run it when changing the GoRoutine engine's clone, zero-statics, channel or destruct paths, the house JSON encoder's boolean handling, or t/1076 and t/1078.

=head1 HOW TO USE

prove -Iblib/lib -Iblib/arch t/1280-issue776-nested-clone-crash.t - needs an ithreads Perl and the built XS; a threadless Perl skips whole by name, never a pass. No Windows skip stands here on purpose.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. Its child uses Developer::Dashboard::GoRoutine and, for the named shapes only, Developer::Dashboard::JSON and JSON::XS.

=head1 EXAMPLES

prove -Iblib/lib -Iblib/arch t/1280-issue776-nested-clone-crash.t

=cut
