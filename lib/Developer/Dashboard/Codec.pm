package Developer::Dashboard::Codec;

use strict;
use warnings;

our $VERSION = '6.59';

use Encode qw(encode);
use Exporter 'import';
use IO::Compress::Gzip qw(gzip $GzipError);
use IO::Uncompress::Gunzip qw(gunzip $GunzipError);
use MIME::Base64 qw(encode_base64 decode_base64);

our @EXPORT_OK = qw(encode_payload decode_payload strip_editor_markers separate_editor_markers strip_transient_params strip_transient_query page_request_mode);

# encode_payload($text)
# Compresses and base64-encodes a text payload.
# Input: scalar text value.
# Output: encoded scalar token or undef for undefined/empty input.
sub encode_payload {
    my ($text) = @_;
    return if !defined $text;
    # Gzip takes bytes. Text the request boundary decoded is
    # characters, and a wide character died in the gzip while a
    # cafe went in as a lone Latin-1 byte; flagged text is UTF-8
    # bytes exactly once here, a byte string stands untouched.
    $text = encode( 'UTF-8', $text ) if utf8::is_utf8($text);

    gzip \$text => \my $zipped
      or die "gzip failed: $GzipError";

    return encode_base64( $zipped, '' );
}

# decode_payload($token)
# Decodes and inflates a previously encoded payload token.
# Input: base64 token scalar.
# Output: decoded text scalar, or undef for undefined/empty input or a
# malformed/tampered token that fails to inflate.
sub decode_payload {
    my ($token) = @_;
    return if !defined $token || $token eq '';

    my $zipped = decode_base64($token);
    my $text;
    my $ok = eval { gunzip \$zipped => \$text or die "gunzip failed: $GunzipError"; 1 };
    return if !$ok;

    return $text;
}

# strip_editor_markers($query)
# Issue 612: drops the editor's own markers from a raw query and
# nothing else. A semicolon is only a pair separator beside a
# marker: an ordinary semicolon value with no marker in its pair
# forwards byte for byte, never split into two parameters, while
# a marker joined by semicolon in either order is dropped and the
# ordinary parameter stands as its own pair. Names are judged
# decoded, so a percent-encoded spelling leaks no more than the
# plain one.
# Input: raw query string. Output: query without editor markers.
sub strip_editor_markers { return _editor_marker_query( $_[0], 0 ); }

# separate_editor_markers($query)
# The same judgement with the markers kept: a marker joined by
# semicolon stands as its own pair, so the one request parser
# reads it and the ordinary pair beside it whole - query, POST
# body and runtime state alike, never face by face. Downstream
# deletes the markers where they must not leave.
sub separate_editor_markers { return _editor_marker_query( $_[0], 1 ); }

# Issue 657: the one transient strip list, shared by CODE
# params() on every face and by the external bookmark roads.
# It is deliberately not strip_editor_markers widened: an
# internal forward must still carry mode whole for the 658
# destination judgement, and a login return its own token.
my @TRANSIENT_PARAMS = qw(token atoken mode instruction
  dd_render dd_play dd_autosave dd_autosave_token dd_ack_nonces dd_ordering);

# strip_transient_params($params)
# Input: parameter hash reference, possibly missing.
# Output: a copy with every transient key gone.
sub strip_transient_params {
    my ($params) = @_;
    return {} if ref($params) ne 'HASH';
    my %kept = %{$params};
    delete @kept{@TRANSIENT_PARAMS};
    return \%kept;
}

# strip_transient_query($query)
# The raw-string face of the same list, for a query leaving
# the machine: ordinary spellings, order, duplicates and
# semicolon values stand byte for byte, a transient key
# joined by semicolon or percent-encoded is dropped alone.
sub strip_transient_query { return _editor_marker_query( $_[0], 0, 1 ); }

sub _editor_marker_query {
    my ( $query, $keep_markers, $transient ) = @_;
    my %transient_key = $transient ? map { $_ => 1 } @TRANSIENT_PARAMS : ();
    return '' if !defined $query;
    my $is_marker = sub {
        my $name = ( split /=/, $_[0], 2 )[0] // '';
        $name =~ s/\+/ /g;
        $name =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;
        return $transient_key{$name}
          || $name =~ /\A(?:dd_render|dd_play|dd_autosave|dd_autosave_token|dd_ack_nonces|dd_ordering)\z/;
    };
    my @parts;
    my $stripped = 0;
    for my $part ( split /&/, $query, -1 ) {
        my @segments = split /;/, $part, -1;
        if ( !grep { $is_marker->($_) } @segments ) { push @parts, $part; next; }
        $stripped = 1;
        # The kept segments go back as pairs the parser reads as
        # pairs: a segment carrying '=' starts a pair, one
        # without continues the value before it, and the pairs
        # join with '&'. Rejoining with ';' folded the pair after
        # a marker into the value before it, because nothing
        # downstream splits a semicolon.
        my @kept;
        my @markers;
        for my $segment (@segments) {
            # An empty segment is the user's too: filter=a;;b is
            # one value, and the empty piece continues it exactly
            # as any segment without '=' does.
            # The marker is dropped alone, no break left behind:
            # a segment without '=' after it still continues the
            # value before it, so filter=a;marker;;b stands whole
            # as a;;b with no spurious parameter beside it.
            if ( $is_marker->($segment) ) { push @markers, $segment; next; }
            if ( @kept && index( $segment, '=' ) < 0 ) {
                $kept[-1] .= ';' . $segment;
            }
            else { push @kept, $segment; }
        }
        push @kept, @markers if $keep_markers;
        push @parts, join '&', @kept if @kept;
    }
    return $stripped ? join( '&', grep { $_ ne '' } @parts ) : $query;
}

# page_request_mode($query_params, $body_params)
# Issue 658: the one judgement of a page request's mode, shared
# by the web and skill dispatch faces so no face reads it its
# own way. The modes are edit, source and render, spelled
# exactly: a case or whitespace variant is no mode this product
# knows, never a render in disguise. An empty or absent mode
# names nothing and the caller keeps its own default. A query
# and a body mode that disagree are bad whole, whichever order
# they stand in, so a render contradicted by an edit can never
# be the one that runs; an unknown mode is bad the same way, so
# it refuses rather than falling through to a face that
# prepares the page. Duplicate mode keys inside one string
# stand whole at the one request parser, an array value, and
# differing duplicates are a contradiction exactly as a query
# and a body mode that disagree; identical duplicates are the
# one mode they name. Every other duplicate key stands
# last-wins as it always has.
# Input: query and body parameter hash references, either
# possibly missing.
# Output: the mode or undef, and a boolean bad flag.
sub page_request_mode {
    my @modes;
    for my $params (@_) {
        next if ref($params) ne 'HASH';
        my $mode = $params->{mode};
        for my $value ( ref($mode) eq 'ARRAY' ? @{$mode} : ($mode) ) {
            next if !defined $value;
            return ( undef, 1 ) if ref($value);
            push @modes, $value if $value ne '';
        }
    }
    return ( undef, 0 ) if !@modes;
    return ( undef, 1 ) if grep { $_ ne $modes[0] } @modes;
    return ( undef, 1 ) if $modes[0] !~ /\A(?:edit|source|render)\z/;
    return ( $modes[0], 0 );
}

1;

__END__

=head1 NAME

Developer::Dashboard::Codec - payload encoding helpers for Developer Dashboard

=head1 SYNOPSIS

  use Developer::Dashboard::Codec qw(encode_payload decode_payload);
  my $token = encode_payload($text);
  my $text  = decode_payload($token);

=head1 DESCRIPTION

This module provides the compact payload transport used by Developer
Dashboard for transient page and action tokens.

=head1 FUNCTIONS

=head2 encode_payload

Compress and base64-encode a text payload.

=head2 decode_payload

Decode and inflate a token back to text.

=head2 strip_editor_markers

Exported on request. Takes a raw query string and returns it with the
editor's own marker parameters dropped and nothing else changed in
intent: an ordinary pair beside a marker stands as its own pair, a
semicolon inside an ordinary value is value text rather than a pair
separator where no marker shares the pair, and a query carrying no
marker at all comes back byte for byte. Parameter names are judged
decoded, so a percent-encoded spelling of a marker is dropped exactly
as the plain one is. An undefined query returns an empty string. The
web and skill dispatch code call it where a query is saved or
redirected, so the markers are not carried into those URLs.

=head2 separate_editor_markers

Exported on request. The same judgement as C<strip_editor_markers>
with the markers kept instead of dropped: a marker joined to an
ordinary pair by a semicolon stands as its own pair, joined with an
ampersand, so the one request parser reads the marker and the ordinary
pair beside it whole rather than folding one into the other's value.
A query carrying no marker comes back byte for byte, and an undefined
query returns an empty string. Downstream code deletes the markers
where they must not leave.

=head2 strip_transient_params

Exported on request. Takes a parameter hash reference, possibly
missing, and returns a copy with the one transient strip list gone:
C<token>, C<atoken>, C<mode>, C<instruction> and the six C<dd_>
editor markers. CODE C<params()> on every render and Ajax face is
handed this copy, so no token or instruction stands beside the
ordinary request pairs, and a missing hash returns an empty one.
The caller's own hash is never changed, so routing and mode
judgements that run before it keep the whole request.

=head2 strip_transient_query

Exported on request. The raw query string face of the same strip
list, for a query leaving the machine in an external bookmark
redirect. Ordinary pairs keep their spellings, order, duplicates
and semicolon values byte for byte; a transient key joined by a
semicolon or spelled percent-encoded is dropped alone, judged by
the name it decodes to. A query carrying no transient key comes
back byte for byte and an undefined query returns an empty string.
Internal forwards do not use it: their mode must travel whole for
the destination to judge.

=head2 page_request_mode

Exported on request. Takes the query and body parameter hash references of
one page request, either possibly missing, and returns the mode or undef
beside a boolean bad flag. The modes are C<edit>, C<source> and C<render>,
spelled exactly, so a case or whitespace variant is unknown rather than a
render in disguise. An absent or empty mode names nothing and returns
undef with the flag clear, leaving the caller its own default. A query and
a body mode that disagree, in either order, and an unknown mode alike
return undef with the flag set, so the caller refuses before anything is
saved or executed. An array value is the duplicate mode keys of one string
standing whole: differing duplicates are a contradiction and bad,
identical duplicates are the one mode they name, and any other reference
is bad. The web and skill dispatch code share this one
judgement, so an editor or a source view stays inert on every judged face;
render prepares a page there, and the action route, which judges no mode,
prepares one too as designed.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module implements the compressed token format used by transient page URLs and action payloads. It gzips text payloads and base64-encodes them for transport, then reverses that process when a token comes back into the runtime.

=head1 WHY IT EXISTS

It exists because token encoding is a core transport contract shared by bookmarks, Ajax helpers, and page/action flows. Keeping that codec in one place prevents subtle mismatches between producers and consumers.

=head1 WHEN TO USE

Use this file when changing token size, encoding behavior, compression handling, or any flow that creates or reads the portable payload tokens used in URLs and form posts.

=head1 HOW TO USE

Import C<encode_payload> and C<decode_payload> where a runtime component needs to turn text into a transport token or recover the original text from one. The interface is intentionally small so the token contract stays easy to reason about.

=head1 WHAT USES IT

It is used by transient page and action flows, by compatibility helpers that still expose tokenised URLs, and by coverage tests that exercise encode/decode stability.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::Codec -e 1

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
