use strict;
use warnings;

# Item 93, RE-PINNED by issue 776 (Ryan ruling, 20 Dec 2026):
# the safe contract, not raw-spawner encode.
#
# The XS backend recognises a boolean by one process-wide
# bool_stash pointer. Upstream CLONE zeroes the statics ON
# PURPOSE: in zero state construction and decode fall back to
# the current interpreter and are thread-safe, and only raw
# blessed-boolean encode (which reads the raw static) refuses
# allow_blessed. Item 93's re-bootstrap of the spawner defeated
# that design: the statics named a spawning clone, so a
# bystander fresh JSON::XS->new crashed or hung on Windows
# (776 builds 1531/1535/1537) and decode silently nulled
# booleans everywhere. No route satisfies raw encode in every
# interpreter plus safe concurrent/bystander statics: one
# pointer cannot name every caller stash. Full restore
# reintroduces concurrent flips and is refused.
#
# Contract pinned here: direct raw JSON::XS blessed-boolean
# encode after any routine refuses cleanly and loudly (the
# allow_blessed error, no value, no crash, no hang, no null),
# whether this interpreter spawned, was the bystander, or
# spawns again; house and stored salvage encode byte-exact;
# decode after routines keeps true/false. t/1076 and 776 AC2
# stand as written. Our own product roads are NOT allowed this
# refusal: t/1280 cells 41-43 pin Menu, Result and SkillManager
# succeeding, cell 44 the is_bool roads (plan 45). Crash/hang shapes live in t/1280 children.

use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Time::HiRes ();
plan tests => 12;    # fixed: 2 controls + 10 contract, exact, above first test

use Developer::Dashboard::JSON qw(json_decode json_encode json_encode_stored);
use Developer::Dashboard::GoRoutine qw(go wait_all channel);
use JSON::XS ();

my $RAW = JSON::XS->new->utf8->canonical;

sub raw_encode {
    my ($value) = @_;
    my $out = eval { $RAW->encode($value) };
    return ( defined $out, defined $out ? $out : ( $@ // '' ) );
}

sub refuses_cleanly {
    my ($value) = @_;
    my ( $ok, $out ) = raw_encode($value);
    # Both real JSON::XS wordings, exact: older "neither
    # allow_blessed nor allow_tags", 4.06 "neither allow_blessed,
    # convert_blessed nor allow_tags" (probed live 20 Dec 2026).
    # Never /neither allow_blessed/ alone: a truncated or
    # different error is not the clean refusal.
    return !$ok && $out =~ /neither allow_blessed(?:, convert_blessed)? nor allow_tags/;
}
my $cafe = "caf\x{e9}";
utf8::upgrade($cafe);
# House/stored pretty canonical bytes, utf8 unflagged, exact.
sub house_exact {
    my ( $value, $want ) = @_;
    my $h = json_encode($value);
    my $st = json_encode_stored($value);
    return !utf8::is_utf8($h) && $h eq $want && $st eq $want;
}
my $want_payload = "{\n   \"flag\" : true,\n   \"label\" : \"caf\xc3\xa9\",\n   \"off\" : false\n}\n";

my $bool = json_decode('true');
my $falseb = json_decode('false');
my $payload_before = json_decode('{"flag":true,"n":1,"off":false}');

# Controls: before any routine runs, the raw backend encodes.
{
    my ( $ok, $out ) = raw_encode($bool);
    ok( $ok && $out eq 'true',
        'control: the raw backend encodes a house boolean before any routine' );
    my ( $ok2, $out2 ) = raw_encode( { flag => $bool, label => 'x' } );
    ok( $ok2 && $out2 =~ /"flag":true/,
        'control: the raw backend encodes a payload carrying a house boolean' );
}

# Criterion 1: after one routine, raw refuses cleanly in the
# spawning interpreter too; house/stored succeed byte-exact.
{
    go sub { 1 };
    wait_all();
    ok( refuses_cleanly($bool),
        'after one routine: raw blessed-boolean encode refuses allow_blessed, no value' );
    ok( refuses_cleanly( { flag => $bool } )
          && house_exact( { flag => $bool, off => $falseb, label => $cafe }, $want_payload ),
        'after one routine: raw payload refuses, house and stored byte-exact true/false/cafe' );
    ok( house_exact( $payload_before,
            "{\n   \"flag\" : true,\n   \"n\" : 1,\n   \"off\" : false\n}\n" ),
        'a value decoded before the routines still house/stored encodes exact after them' );
}

# The witness, pinned to the bystander statement: a routine
# spawns a nested routine; this interpreter, which has not
# itself spawned since that nested spawn, is the bystander -
# its raw encode refuses, and spawning again does not restore
# it. The refusal
# still proves real clones ran: a no-op go could not produce
# it.
{
    channel( slot => 'item93inner', 1 );
    channel( slot => 'item93by', 1 );
    go sub {
        go sub { channel( send => 'item93inner', 'inner-ran' ); };
        my $inner = channel( receive => 'item93inner' );
        channel( send => 'item93by', $inner );
    };
    my $note = channel( receive => 'item93by' );
    wait_all();
    ok( defined $note && $note eq 'inner-ran',
        'witness: a routine spawned a nested routine, which ran and reported' );
    ok( refuses_cleanly($bool),
        'witness: bystander raw encode refuses allow_blessed cleanly - real clones, no crash or null' );
    go sub { 1 };
    wait_all();
    ok( refuses_cleanly($bool)
          && house_exact( { flag => $bool, off => $falseb, label => $cafe }, $want_payload ),
        'witness: spawning again does not re-register statics - raw still refuses cleanly, house/stored exact' );
}

# Criterion 2: after several routines, including routines
# running concurrently, raw still refuses cleanly and
# house/stored still encode byte-exact.
{
    channel( slot => 'item93conc', 4 );
    for ( 1 .. 4 ) {
        go sub {
            Time::HiRes::sleep(0.4);
            channel( send => 'item93conc', 'done' );
        };
    }
    my $got = 0;
    for ( 1 .. 4 ) {
        my $v = channel( receive => 'item93conc' );
        $got++ if defined $v && $v eq 'done';
    }
    wait_all();
    is( $got, 4, 'four concurrent routines each completed and reported' );
    ok( refuses_cleanly($bool),
        'after concurrent routines: raw refuses allow_blessed cleanly, no concurrent flip restored it' );
    ok( house_exact( { flag => $bool, off => $falseb, label => $cafe }, $want_payload ),
        'after concurrent routines: house and stored byte-exact' );
}

# Decode after routines: booleans standing, never null.
{
    my $p = json_decode('{"flag":true,"n":2,"off":false}');
    ok( ref $p->{flag} && ref $p->{off} && $p->{flag} && !$p->{off}
          && house_exact( $p, "{\n   \"flag\" : true,\n   \"n\" : 2,\n   \"off\" : false\n}\n" ),
        'a value decoded after the routines keeps true/false and house/stored encodes exact' );
}



__END__

=head1 NAME

t/1078-engine-boolean-registration.t - issue 776 safe contract: raw XS boolean encode refuses cleanly after routines, house/stored exact

=head1 PURPOSE

Pins the 776 re-pinned contract superseding item 93 raw-spawner encode: one process-wide bool_stash pointer, upstream CLONE zeroes on purpose, so raw blessed-boolean encode after any routine refuses allow_blessed with no value in spawner, bystander and after concurrent routines, while house/stored salvage is byte-exact and decode keeps true/false. Product roads must succeed and are pinned in t/1280 cells 41-43, with the is_bool roads in cell 44 (plan 45).

=head1 WHY IT EXISTS

Item 93 re-bootstrapped the spawner and left statics naming a clone: bystander fresh construction crashed/hung on Windows and decode nulled booleans (776). Zero-statics is upstream's thread-safe state; raw third-party refusal is the recorded limit, never crash, hang or null.

=head1 WHEN TO USE

Run whenever the GoRoutine engine's clone path or the XS
encoder's registration changes, beside item 91's t/1076 and
the engine's own test files.

=head1 HOW TO USE

prove -Ilib t/1078-engine-boolean-registration.t

=head1 WHAT USES IT

Nothing imports this file; it is a test. It uses the product's
own JSON module for house booleans, the product's GoRoutine
engine for the routines and channels, and JSON::XS directly as
the raw backend under grade.

=head1 EXAMPLES

The controls encode a decoded JSON true through JSON::XS
before any routine; one trivial routine runs; the same encodes
are asserted again in the spawning interpreter; a routine then
spawns a nested routine, and this interpreter's raw encode is
asserted refused as the bystander, and still refused cleanly
after it spawns again (no re-registration); four sleeping
routines run concurrently and the refusal plus byte-exact
house/stored encodes are asserted a final time.

=head1 EXPECTED STATE

On master (item-93 repair) the spawner/concurrent raw-refusal cells red because raw encodes; with zero-statics all 12 pass. Windows/Mac unrun never passes.

=cut
