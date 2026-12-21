package Developer::Dashboard::JSON;

use strict;
use warnings;

our $VERSION = '6.59';

use B ();
use Encode qw(decode encode FB_CROAK);
use Exporter 'import';
use JSON::PP ();
use JSON::XS ();
use Scalar::Util qw(blessed refaddr);
use overload ();

our @EXPORT_OK = qw(json_encode json_encode_with_options json_decode json_decode_state json_encode_stored json_decode_stored json_decode_stored_state json_canonical_boolean json_normalize_booleans);

# The canonical pretty encoder's settings are constant for this module, so
# construct it only on the first encode call and reuse it per interpreter.
my $JSON_ENCODER;
# The UTF-8 decoder has one immutable configuration and is reused as well.
my $JSON_DECODER;

# json_encode($value)
# Serializes a Perl value into canonical pretty JSON.
# Input: scalar/array/hash reference.
# Output: JSON text string.
sub json_encode {
    if ( !$JSON_ENCODER ) {
        $JSON_ENCODER = JSON::XS->new->utf8->canonical->pretty;
    }
    return _encode_with_salvage(
        $_[0],
        sub { $JSON_ENCODER->encode( $_[0] ) },
        sub { JSON::PP->new->utf8->canonical->pretty->encode( $_[0] ) },
    );
}

# _encode_with_salvage($value, $encode_sub, $retry_encode_sub)
# Runs one encoder over a value. The happy path is untouched. When the
# encoder refuses the value, the failure path is, in order:
# 1. If the refusal is a blessed value the encoder cannot encode, the
#    failure is replaced by a located one: the walk names the path to
#    the first unencodable blessed value and its class - never the
#    value itself - instead of the bare backend text.
# 2. If the walk finds no culprit, the encode is retried once with
#    every boolean-class value converted to the encoder's native
#    boolean class, through the pure-Perl backend configured with
#    the same settings. This is the flipped-process case (the second
#    item 91 isolation): after the GoRoutine engine's cloned
#    interpreters have run in a process, the XS backend refuses the
#    house boolean class itself - on this stack that class IS the
#    backend's native boolean class (JSON::XS::true is a
#    JSON::PP::Boolean), and even a freshly registered boolean_values
#    pair is refused, so no value conversion alone can succeed
#    through the XS backend in that state, while is_bool still
#    holds, which is why the walk finds no culprit. The pure-Perl
#    backend's boolean handling does not depend on the broken XS
#    state, and with the same settings its output is byte-identical
#    to the XS backend's, so the retry changes nothing but the
#    engine. The conversion preserves each value's JSON type as
#    true or false.
# 3. If the retry also fails, the original backend error is rethrown
#    exactly as raised (a recursive structure, invalid text).
# Nothing else is converted here: a value that presents as a boolean
# is normalized at the payload boundary (see json_normalize_booleans),
# and arbitrary blessed objects are never silently unwrapped.
# Input: the value, the primary encoder callback, and the retry
#        encoder callback (the pure-Perl backend, same settings).
# Output: JSON text string.
sub _encode_with_salvage {
    my ( $value, $encode_sub, $retry_encode_sub ) = @_;
    my $encoded = eval { $encode_sub->($value) };
    return $encoded if !$@;
    my $original_error = $@;
    my $culprit = _first_unencodable($value);
    if ($culprit) {
        my ( $path, $class ) = @{$culprit};
        die "Unable to encode the value at $path: it is a blessed value of class '$class', "
          . "which the house JSON encoder does not support\n";
    }
    my $converted = _convert_booleans($value);
    my $retry = eval { $retry_encode_sub->($converted) };
    return $retry if !$@;
    die $original_error;
}

# _convert_booleans($value)
# Deep-copies a value, replacing every boolean-class value (anything
# JSON::XS::is_bool accepts) by the backend's native boolean of the
# same truth. Plain structures are copied as they are; any other
# blessed value is left in place. A reference seen twice (a cycle or
# a shared container) is left as the original reference, so the copy
# walk always terminates and the retry simply fails, after which the
# caller rethrows the original error.
# Input: any Perl value.
# Output: the converted copy.
sub _convert_booleans {
    my ( $value, $seen ) = @_;
    $seen ||= {};
    return $value if !ref $value;
    return $value ? JSON::XS::true() : JSON::XS::false()
      if JSON::XS::is_bool($value);
    return $value if blessed $value;
    if ( ref $value eq 'HASH' ) {
        return $value if $seen->{ refaddr($value) }++;
        return { map { $_ => _convert_booleans( $value->{$_}, $seen ) } keys %{$value} };
    }
    if ( ref $value eq 'ARRAY' ) {
        return $value if $seen->{ refaddr($value) }++;
        return [ map { _convert_booleans( $_, $seen ) } @{$value} ];
    }
    return $value;
}

# _first_unencodable($value)
# Finds the first blessed value, in canonical traversal order (hash keys
# sorted, array elements in order), that the house encoder cannot encode:
# a blessed value that is neither a known boolean class nor able to speak
# for itself through TO_JSON or FREEZE. Plain references are descended
# into; anything else is a leaf the encoder handles natively.
# Input: any Perl value.
# Output: array reference of the rendered path and the class name, or
# undef when every value in the structure is encodable.
sub _first_unencodable {
    my ( $value, $path, $seen ) = @_;
    $path = '$' if !defined $path;
    $seen ||= {};
    return undef if !ref $value;
    if ( blessed $value ) {
        return undef if JSON::XS::is_bool($value);
        return undef if $value->can('TO_JSON') || $value->can('FREEZE');
        return [ $path, blessed $value ];
    }
    return undef if $seen->{ refaddr($value) }++;
    if ( ref $value eq 'HASH' ) {
        for my $key ( sort keys %{$value} ) {
            my $found = _first_unencodable( $value->{$key}, $path . _path_step($key), $seen );
            return $found if $found;
        }
        return undef;
    }
    if ( ref $value eq 'ARRAY' ) {
        for my $index ( 0 .. $#{$value} ) {
            my $found = _first_unencodable( $value->[$index], $path . "->[$index]", $seen );
            return $found if $found;
        }
        return undef;
    }
    return undef;
}

# _path_step($key)
# Renders one hash-key step of a value path for encoder and normalizer
# error messages. Identifier-shaped keys render bare; anything else is
# single-quoted with its quotes and backslashes escaped.
# Input: hash key string.
# Output: path step string.
sub _path_step {
    my ($key) = @_;
    return "->{$key}" if $key =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
    my $quoted = $key;
    $quoted =~ s/([\\'])/\\$1/g;
    return "->{'$quoted'}";
}

# json_canonical_boolean($flag)
# Returns the canonical boolean value for a truth flag: the exact class
# the house decoder produces for a JSON true or false, which the house
# encoder encodes back as the JSON literal, preserving the value's JSON
# type. The two values are built once through the house decoder and
# reused.
# Input: truth flag.
# Output: canonical boolean value.
my $CANONICAL_BOOLEANS;

sub json_canonical_boolean {
    my ($flag) = @_;
    if ( !$CANONICAL_BOOLEANS ) {
        $CANONICAL_BOOLEANS = [ _json_decoder()->decode('true'), _json_decoder()->decode('false') ];
    }
    return $CANONICAL_BOOLEANS->[ $flag ? 0 : 1 ];
}

# _presents_as_boolean($value)
# Reports whether a value presents as a boolean: a known boolean class,
# or a blessed object carrying boolean behaviour (a bool overload). Such
# a value has a definite truth value and no other JSON representation.
# Input: any Perl value.
# Output: boolean.
sub _presents_as_boolean {
    my ($value) = @_;
    return 0 if !blessed $value;
    return 1 if JSON::XS::is_bool($value);
    return overload::Method( $value, 'bool' ) ? 1 : 0;
}

# json_normalize_booleans($value)
# Deep-copies a config-derived value tree for the payload boundary: every
# value that presents as a boolean is converted to the canonical boolean
# class (see json_canonical_boolean), so its JSON type survives as true
# or false exactly as the source wrote it; plain values pass through
# unchanged in shape. Any other blessed value is refused where it stands:
# the error names the path to the value and its class, never the value.
# Input: any Perl value, typically a hash reference of config data.
# Output: the normalized copy.
sub json_normalize_booleans {
    my ( $value, $path, $seen ) = @_;
    $path = '$' if !defined $path;
    $seen ||= {};
    return $value if !ref $value;
    if ( blessed $value ) {
        return json_canonical_boolean( $value ? 1 : 0 ) if _presents_as_boolean($value);
        die "Unsupported blessed value of class '" . blessed($value) . "' at $path: "
          . "config-derived data may carry plain values and booleans only\n";
    }
    if ( ref $value eq 'HASH' ) {
        die "Unable to normalize a recursive value at $path\n" if $seen->{ refaddr($value) }++;
        return { map { $_ => json_normalize_booleans( $value->{$_}, $path . _path_step($_), $seen ) } keys %{$value} };
    }
    if ( ref $value eq 'ARRAY' ) {
        die "Unable to normalize a recursive value at $path\n" if $seen->{ refaddr($value) }++;
        my @copy;
        for my $index ( 0 .. $#{$value} ) {
            push @copy, json_normalize_booleans( $value->[$index], $path . "->[$index]", $seen );
        }
        return \@copy;
    }
    die "Unsupported reference of type '" . ref($value) . "' at $path: "
      . "config-derived data may carry plain values and booleans only\n";
}

# json_encode_with_options($value, %opts)
# Serializes a Perl value with explicit, named JSON::XS option choices
# (DD-1002) - the option-variant form this module's own POD describes for
# call sites that legitimately need a different combination from
# json_encode()'s fixed utf8+canonical+pretty defaults (e.g. ASCII-safe
# output for embedding in a shell-generated source file, or a compact
# canonical digest input that must never pretty-print so the hash stays
# stable). "canonical" is always on, matching every call site this
# centralizes - there is no known case in this codebase that needs
# non-canonical key ordering. Every other option defaults OFF, matching
# JSON::XS's own default, so a caller only names what it actually needs.
# Input: scalar/array/hash reference, plus optional %opts: "ascii" (escape
# non-ASCII to \uXXXX), "pretty" (indented multi-line output), "utf8"
# (encode the result as UTF-8 bytes rather than a Perl character string).
# Output: JSON text string.
sub json_encode_with_options {
    my ( $value, %opts ) = @_;
    my $json = JSON::XS->new->canonical(1);
    $json = $json->ascii(1)  if $opts{ascii};
    $json = $json->pretty(1) if $opts{pretty};
    $json = $json->utf8(1)   if $opts{utf8};
    my $retry_json = JSON::PP->new->canonical(1);
    $retry_json = $retry_json->ascii(1)  if $opts{ascii};
    $retry_json = $retry_json->pretty(1) if $opts{pretty};
    $retry_json = $retry_json->utf8(1)   if $opts{utf8};
    return _encode_with_salvage(
        $value,
        sub { $json->encode( $_[0] ) },
        sub { $retry_json->encode( $_[0] ) },
    );
}

# json_decode($json)
# Parses JSON text into a Perl data structure.
# Input: JSON text string.
# Output: decoded Perl value.
sub json_decode {
    # The utf8 decoder reads bytes: text standing in a decoded
    # instruction or request is encoded here, at the one JSON
    # boundary, never a wide-character death in one caller and
    # mojibake in another. Bytes stand as they arrived.
    my ($json) = @_;
    $json = encode( 'UTF-8', $json ) if defined $json && utf8::is_utf8($json);
    return _json_decoder()->decode($json);
}

# _json_decoder()
# Returns the module's lazily initialized UTF-8 JSON decoder.
# Input: none.
# Output: a configured JSON::XS decoder object, reused in this interpreter.
sub _json_decoder {
    if ( !$JSON_DECODER ) {
        $JSON_DECODER = JSON::XS->new->utf8;
    }
    return $JSON_DECODER;
}

# json_decode_state($json)
# Parses cached runtime state that a concurrent writer may be replacing.
# Runtime state files are written to a temporary path and renamed into place, so
# a reader can legitimately observe the destination while it is still empty or
# only partially written. Such an observation means "no usable state right now",
# not "corrupt data", so it must not be fatal to the caller.
# Input: JSON text string, possibly undef, empty, or truncated.
# Output: decoded Perl value, or undef when no complete payload is available.
sub json_decode_state {
    my ($json) = @_;
    return undef if !defined $json;
    return undef if $json !~ /\S/;
    my $decoded = eval { json_decode($json) };
    return $decoded if !$@;
    return undef;
}

# Stored JSON (issue 753): records that carry filesystem paths,
# commands or environment values back to the operating system.
# The utf8 house encoder treats an unflagged byte string as
# Latin-1 characters, so UTF-8 path bytes double-encode and a
# Latin-1 byte becomes a different directory; Perl eq greens
# through upgrade, which is how a standing runtime read gone.
# The stored pair is byte JSON instead: a flagged string is
# text and rides as its UTF-8 bytes, an unflagged string rides
# as the bytes it already is, and on read a string whose bytes
# are valid UTF-8 comes back flagged text (the same bytes to
# the filesystem) while bytes that are not valid UTF-8 stay
# bytes, whole. That is also the C writer's form: raw path
# bytes in the same canonical pretty envelope, so neither
# side rewrites runtime.json on encoding alone. Wire and CLI
# output keep the utf8 encoder: they speak text to a browser
# or a terminal, never a path back to the disk.

# _is_string_scalar($value)
# Whether a plain scalar stands as a string, judged by its
# flags so a number is never stringified into a JSON string.
# Input: plain scalar. Output: boolean.
sub _is_string_scalar {
    return ( B::svref_2object( \$_[0] )->FLAGS & B::SVf_POK() ) ? 1 : 0;
}

# _stored_bytes_string($string)
# One string as byte-characters for the non-utf8 backend: text
# first becomes its UTF-8 bytes, bytes stand, and each byte
# then stands as the character of its own value, so the
# backend emits it raw instead of re-encoding it.
# Input: string. Output: string of characters 0-255.
sub _stored_bytes_string {
    my ($string) = @_;
    my $bytes = utf8::is_utf8($string) ? encode( 'UTF-8', $string ) : $string;
    return $string if $bytes !~ /[^\x00-\x7f]/;
    return decode( 'iso-8859-1', $bytes );
}

# _stored_encode_value($value, $ancestors)
# Deep-copies plain containers with every string and key in
# byte-character form. Numbers, booleans, undef and blessed
# values stand exactly as they are, so the salvage walk and
# the backend judge them as before. The seen set is the
# current path only, never the whole walk: a container shared
# by two fields, two keys of one hash, or two depths is copied
# byte-true at every occurrence (leaving a repeat original
# would hand flagged text to the byte backend, which writes
# "?" for it, whichever field hash order reached second),
# while a container that is its own ancestor is a cycle and
# dies here, bounded, before any file is touched.
# Input: any value. Output: the copy.
sub _stored_encode_value {
    my ( $value, $ancestors ) = @_;
    $ancestors ||= {};
    if ( !ref $value ) {
        return $value if !defined $value || !_is_string_scalar($value);
        return _stored_bytes_string($value);
    }
    return $value if blessed $value;
    return $value if ref $value ne 'HASH' && ref $value ne 'ARRAY';
    my $addr = refaddr($value);
    die "Unable to encode stored JSON: the value contains a cycle\n"
      if $ancestors->{$addr};
    local $ancestors->{$addr} = 1;
    if ( ref $value eq 'HASH' ) {
        my %copy;
        for my $key ( keys %{$value} ) {
            $copy{ _stored_bytes_string($key) } = _stored_encode_value( $value->{$key}, $ancestors );
        }
        return \%copy;
    }
    return [ map { _stored_encode_value( $_, $ancestors ) } @{$value} ];
}

# json_encode_stored($value)
# Canonical pretty stored JSON, as bytes: see the stored-JSON
# note above. ASCII and flagged text encode byte-identical to
# json_encode; only unflagged non-ASCII bytes differ, and they
# differ by standing true.
# Input: scalar/array/hash reference. Output: JSON bytes.
sub json_encode_stored {
    my $value = _stored_encode_value( $_[0] );
    my $encoded = _encode_with_salvage(
        $value,
        sub { JSON::XS->new->canonical->pretty->encode( $_[0] ) },
        sub { JSON::PP->new->canonical->pretty->encode( $_[0] ) },
    );
    return encode( 'iso-8859-1', $encoded );
}

# _stored_unicode_escape($escape)
# One backslash escape inside a stored string token. A \u
# escape names a character, never a byte, so a non-ASCII one
# becomes that character's UTF-8 bytes before the byte
# backend reads the token - otherwise \u00e9 and a raw Latin-1
# byte would collapse into one. Surrogate pairs combine; an
# ASCII or control escape, a lone surrogate and every other
# escape stand for the backend to judge as before.
# Input: the escape body after the backslash.
# Output: replacement bytes.
sub _stored_unicode_escape {
    my ($escape) = @_;
    return "\\$escape" if $escape !~ /\Au[0-9a-fA-F]{4}/;
    my @codes = $escape =~ /u([0-9a-fA-F]{4})/g;
    if ( @codes == 2 ) {
        my ( $high, $low ) = map { hex } @codes;
        if ( $high >= 0xD800 && $high <= 0xDBFF && $low >= 0xDC00 && $low <= 0xDFFF ) {
            return encode( 'UTF-8',
                chr( 0x10000 + ( $high - 0xD800 ) * 0x400 + ( $low - 0xDC00 ) ) );
        }
        return join '', map { _stored_unicode_escape("u$_") } @codes;
    }
    my $code = hex $codes[0];
    return "\\$escape" if $code < 0x80 || ( $code >= 0xD800 && $code <= 0xDFFF );
    return encode( 'UTF-8', chr $code );
}

# _stored_decode_string($string)
# One decoded byte-character string back to its standing form:
# valid UTF-8 bytes are text and come back flagged, any other
# bytes stay bytes whole, ASCII stands plain.
# Input: string of characters 0-255. Output: string.
sub _stored_decode_string {
    my ($string) = @_;
    return $string if $string =~ /[^\x00-\xff]/;
    my $bytes = encode( 'iso-8859-1', $string );
    return $bytes if $bytes !~ /[^\x00-\x7f]/;
    my $text = eval { decode( 'UTF-8', $bytes, FB_CROAK ) };
    return defined $text ? $text : $bytes;
}

# _stored_decode_value($value)
# Walks a byte-backend decode, restoring every string and key
# by _stored_decode_string. Numbers and booleans stand.
# Input: decoded value. Output: the restored value.
sub _stored_decode_value {
    my ($value) = @_;
    if ( !ref $value ) {
        return $value if !defined $value || !_is_string_scalar($value);
        return _stored_decode_string($value);
    }
    return $value if blessed $value;
    if ( ref $value eq 'HASH' ) {
        my %copy;
        for my $key ( keys %{$value} ) {
            $copy{ _stored_decode_string($key) } = _stored_decode_value( $value->{$key} );
        }
        return \%copy;
    }
    return [ map { _stored_decode_value($_) } @{$value} ] if ref $value eq 'ARRAY';
    return $value;
}

# json_decode_stored($json)
# Parses stored JSON bytes: see the stored-JSON note above.
# Raw non-UTF-8 bytes in a string are a path standing true,
# never a parse death; torn or malformed JSON still dies as
# json_decode dies.
# Input: JSON bytes. Output: decoded Perl value.
sub json_decode_stored {
    my ($json) = @_;
    $json = encode( 'UTF-8', $json ) if defined $json && utf8::is_utf8($json);
    if ( defined $json ) {
        $json =~ s{("(?:\\.|[^"\\])*")}{
            my $token = $1;
            $token =~ s{\\(u[0-9a-fA-F]{4}(?:\\u[0-9a-fA-F]{4})?|.)}{ _stored_unicode_escape($1) }ges;
            $token;
        }ges;
    }
    return _stored_decode_value( JSON::XS->new->decode($json) );
}

# json_decode_stored_state($json)
# The forgiving stored decode, json_decode_state's twin for
# state files a concurrent writer may be replacing.
# Input: JSON bytes, possibly undef or truncated.
# Output: decoded value, or undef when none is available.
sub json_decode_stored_state {
    my ($json) = @_;
    return undef if !defined $json;
    return undef if $json !~ /\S/;
    my $decoded = eval { json_decode_stored($json) };
    return $decoded if !$@;
    return undef;
}

# CLONE()
# A cloned interpreter must not inherit this module's cached
# backend objects (issue 776): a JSON::XS decoder caches its
# boolean singleton pointers inside its own C struct, and
# cloning copies those pointers naming the parent interpreter,
# so a cloned decoder decodes true and false through foreign
# storage. Clearing the encoder, decoder and canonical pair
# here lets each interpreter build its own, in its own pool;
# the spawning interpreter's caches stand untouched.
sub CLONE {
    $JSON_ENCODER       = undef;
    $JSON_DECODER       = undef;
    $CANONICAL_BOOLEANS = undef;
    return;
}

1;

__END__

=head1 NAME

Developer::Dashboard::JSON - JSON::XS wrapper for Developer Dashboard

=head1 SYNOPSIS

  use Developer::Dashboard::JSON qw(json_encode json_decode);

=head1 DESCRIPTION

This module centralizes JSON encoding and decoding so the project uses a
single consistent JSON backend and output style.

=head1 FUNCTIONS

=head2 json_encode

Encode a Perl value as canonical pretty JSON.

=head2 json_encode_with_options

Encode a Perl value as canonical JSON with explicit C<ascii>/C<pretty>/C<utf8>
option choices (DD-1002), for call sites that need a different combination
than C<json_encode>'s fixed defaults.

=head2 json_encode_stored, json_decode_stored, json_decode_stored_state

Byte JSON for stored records that carry filesystem paths, commands or
environment values (issue 753): flagged text rides as UTF-8 bytes,
unflagged bytes stand raw, valid UTF-8 reads back flagged and invalid
bytes stay bytes, so a path round-trips byte-identical and matches the
C writer's raw form. The state form is the forgiving decode.

=head2 json_decode

Decode JSON text into a Perl value.

=head2 json_canonical_boolean

Return the canonical boolean value for a truth flag: the class the
house decoder produces for a JSON true or false, which the house
encoder encodes back as the JSON literal.

=head2 json_normalize_booleans

Deep-copy a config-derived value tree, converting every value that
presents as a boolean (a known boolean class, or a blessed object with
boolean behaviour) to the canonical boolean class, so its JSON type
survives as true or false. Any other blessed value is refused with an
error naming the path to the value and its class, never the value.

=head2 json_decode_state

  my $state = json_decode_state($json);

The forgiving decode, for state files a torn or half-written run may have
left behind. Takes one JSON string and returns the decoded value, or undef
when the argument is undefined, holds no non-space character, or does not
parse. It never dies on bad input, which is the whole difference from
json_decode: a caller that must tell absent from corrupt uses that one.

=head2 CLONE

Perl's ithreads special, called by Perl itself when an interpreter
is cloned. It clears this module's cached encoder, cached
decoder and cached canonical boolean pair in the new interpreter,
so JSON work in a cloned interpreter builds its own state rather
than using the state it was cloned from. It is not a caller face:
nothing should call it directly, and no return value is promised.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module centralizes JSON handling on top of C<JSON::XS>. It provides one canonical pretty encoder and one decoder so the runtime, helper scripts, and tests all use the same backend and the same output style. The fixed-configuration encoder and UTF-8 decoder are constructed lazily once per interpreter and reused, avoiding per-call object allocation. The option-based encoder constructs an encoder per call because its settings vary dynamically.

=head1 WHY IT EXISTS

It exists because the project has a hard rule to use C<JSON::XS> and to avoid drifting JSON styles. By routing JSON encode/decode through one module, the dashboard avoids backend mismatch and keeps test fixtures and CLI output stable.

=head1 WHEN TO USE

Use this file when a feature needs JSON text, when pretty/canonical output expectations change, or when you are auditing the codebase for JSON backend drift.

=head1 HOW TO USE

Import C<json_encode> and C<json_decode> from this module instead of constructing C<JSON::XS> ad hoc in feature code. Small compatibility helpers such as C<Developer::Dashboard::DataHelper> should still route back here. Use C<json_decode_state> for potentially incomplete runtime-state files; it returns undef for unavailable or invalid input and can decode a later valid payload using the same decoder.

=head1 WHAT USES IT

It is used across the runtime by config, web, path, collector, skill, and helper flows, as well as by tests that assume canonical JSON output.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::JSON -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/21-refactor-coverage.t t/00-load.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
