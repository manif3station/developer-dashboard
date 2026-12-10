use strict;
use warnings;

# Item 93: the engine defect underneath item 91.
#
# The XS backend encoder recognises a boolean by pointer
# comparison against process-wide C statics - the boolean class
# stash pointer and the two singleton pointers - written once
# at module boot. Cloning an interpreter runs the module's
# clone hook, which zeroes those statics; the decoder and the
# singleton accessors recover through a lazy per-interpreter
# lookup, but the encoder's boolean tests read the raw static,
# so from the first clone onward no blessed boolean is
# recognised in any interpreter. The GoRoutine engine clones
# the calling interpreter for every routine, so the first go
# routine in a process is what flips it - the injury item 91's
# live-serve failure stood on.
#
# The ruled fix: in eng_go, after the clone and the context
# restore, the encoder module's boot registration runs again in
# the spawning interpreter, guarded to when that module is
# loaded there. These pins grade that fix at engine level,
# through the RAW backend encoder (JSON::XS directly) - never
# through the house json_encode, whose item 91 retry would mask
# the very defect this item fixes.
#
# The known limit, pinned openly by the witness block: a cloned
# routine's own interpreter still cannot encode blessed
# booleans, and concurrent encoders across interpreters are not
# all correct at once; the complete fix is per-interpreter
# state in the encoder itself, which is upstream's ground.

use Test::More;
use Time::HiRes ();

use Developer::Dashboard::JSON qw(json_decode);
use Developer::Dashboard::GoRoutine qw(go wait_all channel);
use JSON::XS ();

my $RAW = JSON::XS->new->utf8->canonical;

sub raw_encode {
    my ($value) = @_;
    my $out = eval { $RAW->encode($value) };
    return ( defined $out, defined $out ? $out : ( $@ // '' ) );
}

my $bool = json_decode('true');
my $payload_before = json_decode('{"flag":true,"n":1}');

# Controls: before any routine runs, the raw backend encodes.
{
    my ( $ok, $out ) = raw_encode($bool);
    ok( $ok && $out eq 'true',
        'control: the raw backend encodes a house boolean before any routine' );
    my ( $ok2, $out2 ) = raw_encode( { flag => $bool, label => 'x' } );
    ok( $ok2 && $out2 =~ /"flag":true/,
        'control: the raw backend encodes a payload carrying a house boolean' );
}

# Criterion 1: after one routine completes, the spawning
# interpreter still encodes through the raw backend.
{
    go sub { 1 };
    wait_all();
    my ( $ok, $out ) = raw_encode($bool);
    ok( $ok && $out eq 'true',
        'after one routine: the spawning interpreter encodes a house boolean through the raw backend' );
    my ( $ok2, $out2 ) = raw_encode( { flag => $bool, label => 'x' } );
    ok( $ok2 && $out2 =~ /"flag":true/,
        'after one routine: the spawning interpreter encodes a payload carrying a house boolean' );
    my ( $ok3, $out3 ) = raw_encode($payload_before);
    ok( $ok3 && $out3 =~ /"flag":true/,
        'a value decoded before the routines still encodes after them' );
}

# The witness: inside a routine, the raw backend still refuses
# - proving a real clone ran (a no-op go could not produce that
# refusal) and pinning the known limit as recorded.
{
    channel( slot => 'item93wit', 1 );
    go sub {
        require JSON::XS;
        require Developer::Dashboard::JSON;
        my $b = Developer::Dashboard::JSON::json_decode('true');
        my $res;
        if ( eval { JSON::XS->new->utf8->canonical->encode($b); 1 } ) {
            $res = 'encoded';
        }
        else {
            $res = 'died: ' . ( $@ // '' );
        }
        channel( send => 'item93wit', $res );
    };
    my $wit = channel( receive => 'item93wit' );
    wait_all();
    ok( defined $wit && $wit =~ /^died: .*neither allow_blessed/,
        'witness: inside a routine the raw backend still refuses - a real clone ran, and the known limit stands' );
}

# Criterion 2: after several routines, including routines
# running concurrently, the spawning interpreter still encodes.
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
    my ( $ok, $out ) = raw_encode($bool);
    ok( $ok && $out eq 'true',
        'after concurrent routines: the spawning interpreter still encodes a house boolean through the raw backend' );
    my ( $ok2, $out2 ) = raw_encode( { flag => $bool, label => 'x' } );
    ok( $ok2 && $out2 =~ /"flag":true/,
        'after concurrent routines: the spawning interpreter still encodes a payload carrying a house boolean' );
}

# Criterion 3, second half: a value decoded after the routines
# encodes.
{
    my $payload_after = json_decode('{"flag":true,"n":2}');
    my ( $ok, $out ) = raw_encode($payload_after);
    ok( $ok && $out =~ /"flag":true/,
        'a value decoded after the routines encodes' );
}

done_testing();

__END__

=head1 NAME

t/1078-engine-boolean-registration.t - item 93 pins: the GoRoutine engine restores the XS encoder's boolean registration in the spawning interpreter after a clone

=head1 PURPOSE

Pin the engine-level contract of item 93: in a process with the
XS backend encoder loaded, after one go routine completes - and
again after several routines, including concurrent ones - the
spawning interpreter encodes a house boolean and a payload
carrying one through the raw backend encoder, and values
decoded before and after the routines both encode. A witness
block pins the known limit: inside a routine the raw backend
still refuses, which is also the proof a real clone ran.

=head1 WHY IT EXISTS

The backend encoder recognises booleans by pointer comparison
against process-wide statics written at module boot; cloning
an interpreter zeroes them, and the encoder's boolean tests
read the raw static, so the first go routine in a process
stopped every later raw encode of a blessed boolean in the
spawning interpreter - the flip underneath item 91's live-serve
failure. The fix re-runs the encoder's boot registration in
the spawning interpreter after each clone. These pins grade
the raw backend directly, because the house encoder's item 91
retry would mask the defect.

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
attempts the same encode inside its own interpreter and
reports its refusal over a channel; four sleeping routines run
concurrently and the encodes are asserted a final time.

=head1 EXPECTED STATE

At the TDD base the controls and the witness pass and every
post-routine encode in the spawning interpreter fails with the
backend's boolean refusal. With the engine fix in place, every
assertion passes, the witness's in-routine refusal included -
that refusal is the recorded limit, not a regression.

=cut
