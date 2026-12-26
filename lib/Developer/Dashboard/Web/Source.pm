package Developer::Dashboard::Web::Source;

use strict;
use warnings;

our $VERSION = '6.59';

use Exporter qw(import);

our @EXPORT_OK = qw(source_authority authority_parts effective_authority_port valid_port);

# source_authority($value)
# Extracts one source URL's authority. Paths, queries and fragments are
# excluded; opaque null origins, userinfo and whitespace are rejected.
# Input: one raw Origin or Referer value.
# Output: host[:port] authority, or undef when it is not a clean URL source.
sub source_authority {
    my ($value) = @_;
    return undef if !defined $value || ref $value;
    $value =~ s/^\s+//;
    $value =~ s/\s+$//;
    return undef if $value eq '' || lc($value) eq 'null';
    return undef if $value !~ m{\A[A-Za-z][A-Za-z0-9+.-]*://([^/?#]+)}s;
    my $authority = $1;
    return undef if $authority =~ /[\@\s]/;
    return $authority;
}

# authority_parts($authority)
# Separates a hostname or bracketed IPv6 authority from an optional port
# spelling, preserving whether a port delimiter was present even when its
# value is malformed. Callers can therefore reject an invalid explicit port
# without treating a host with no port as malformed.
# Input: one host[:port] or [IPv6][:port] authority.
# Output: hash reference with host, has_port, port and valid keys, or undef.
sub authority_parts {
    my ($authority) = @_;
    return undef if !defined $authority || ref $authority || $authority eq '';
    return undef if $authority =~ /[\@\s\/?#]/;

    my ( $host, $port_text, $has_port );
    if ( $authority =~ /\A(\[[^\]]+\])(?::(.*))?\z/s ) {
        ( $host, $port_text ) = ( $1, $2 );
        $has_port = defined $port_text ? 1 : 0;
    }
    elsif ( $authority =~ /\A([^:\[\]]+)(?::(.*))?\z/s ) {
        ( $host, $port_text ) = ( $1, $2 );
        $has_port = defined $port_text ? 1 : 0;
    }
    else {
        return undef;
    }

    my $port = $has_port ? valid_port($port_text) : undef;
    return {
        host     => $host,
        has_port => $has_port,
        port     => $port,
        valid    => !$has_port || defined $port ? 1 : 0,
    };
}

# valid_port($value)
# Validates one TCP port without numeric conversion of unbounded input.
# Input: scalar port spelling.
# Output: integer from 1 through 65535, or undef when invalid.
sub valid_port {
    my ($value) = @_;
    return undef if !defined $value || ref $value || $value !~ /\A[0-9]+\z/;
    my $digits = "$value";
    $digits =~ s/\A0+//;
    return undef if $digits eq '' || length($digits) > 5;
    my $port = 0 + $digits;
    return $port <= 65535 ? $port : undef;
}

# effective_authority_port($authority, $default)
# Returns the explicit valid port in one authority, or the supplied valid
# scheme default when the authority has no port. Malformed explicit ports
# never fall back to a default.
# Input: host[:port] or [IPv6][:port] authority and optional default port.
# Output: integer from 1 through 65535, or undef when no effective port exists.
sub effective_authority_port {
    my ( $authority, $default ) = @_;
    my $parts = authority_parts($authority) or return undef;
    return undef if !$parts->{valid};
    return $parts->{port} if $parts->{has_port};
    return valid_port($default);
}

1;

__END__

=head1 NAME

Developer::Dashboard::Web::Source - shared browser source authority parsing

=head1 PURPOSE

Provide the small parsing rules used by the dashboard web application and its
WebSocket handshake when they judge an Origin or Referer authority.

=head1 WHY IT EXISTS

The HTTP request guard and WebSocket handshake must agree on URL authority
boundaries and effective ports. Keeping the parser in this lightweight module
prevents either layer from growing a second, drifting port judge.

=head1 WHEN TO USE

Use these functions when a trusted browser source must be matched to a
serving port, or when validating an explicit Host port.

=head1 HOW TO USE

Import only the functions needed by the caller:

    use Developer::Dashboard::Web::Source qw(source_authority effective_authority_port);

Call C<source_authority> before judging an Origin or Referer, then pass its
authority to C<effective_authority_port> with the default for its scheme.
Use C<authority_parts> when the caller must distinguish an absent Host port
from a malformed explicit one. Use C<valid_port> for a serving port supplied
by runtime configuration or environment state.

=head1 WHAT USES IT

C<Developer::Dashboard::Web::App> uses the source and effective-port helpers
for cross-site request checks. C<Developer::Dashboard::WebSocket> uses the
same helpers for handshake source and Host-port checks.

=head1 EXAMPLES

    my $authority = source_authority('https://localhost:443/page');
    my $port = effective_authority_port($authority, 443);

    my $host = authority_parts('localhost:7531');
    die 'wrong listener port' if !$host->{valid} || $host->{port} != 7531;

=head1 FUNCTIONS

=head2 source_authority($value)

Extracts the authority from one Origin or Referer URL. It excludes path,
query and fragment data, and rejects opaque null origins, userinfo and
whitespace inside the authority.

=over 4

=item Arguments

One scalar raw Origin or Referer value.

=item Returns

The C<host[:port]> authority, or C<undef> for an invalid or unsupported
source value.

=item Example

    my $authority = source_authority('https://localhost:443/page');

=back

=head2 authority_parts($authority)

Separates a hostname or bracketed IPv6 authority from its optional port and
preserves whether a port delimiter appeared even when its value is invalid.

=over 4

=item Arguments

One scalar C<host[:port]> or C<[IPv6][:port]> authority.

=item Returns

A hash reference with C<host>, C<has_port>, C<port> and C<valid> keys, or
C<undef> for an unparseable authority. C<port> is C<undef> for an absent or
invalid port.

=item Example

    my $parts = authority_parts('[::1]:7531');
    die 'invalid port' if !$parts || !$parts->{valid};

=back

=head2 effective_authority_port($authority, $default)

Returns the explicit port in a valid authority or validates and returns the
provided scheme default when no port was written. A malformed explicit port
never falls back to the default.

=over 4

=item Arguments

One scalar host authority and an optional scalar default port.

=item Returns

An integer from 1 through 65535, or C<undef> if neither an explicit valid
port nor a valid default exists.

=item Example

    my $port = effective_authority_port('localhost', 443);

=back

=head2 valid_port($value)

Validates a port spelling as ASCII decimal digits and a TCP port number in
the supported range.

=over 4

=item Arguments

One scalar port spelling.

=item Returns

An integer from 1 through 65535, or C<undef> for a non-ASCII spelling, zero,
an out-of-range value, or a non-scalar argument.

=item Example

    my $port = valid_port('7531');

=back

=cut
