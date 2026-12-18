package Developer::Dashboard::Crypto::PBKDF2;

use strict;
use warnings;
our $VERSION = '6.59';

our $BACKEND;

# native_available()
# Checks whether the shared XS extension and a compatible OpenSSL PBKDF2
# implementation are available.
# Input: none.
# Output: boolean true when XS and libcrypto are available, false otherwise.
sub native_available {
    my ($class) = @_;
    return $BACKEND ? 1 : 0 if defined $BACKEND;
    $BACKEND = _native_xs_available() ? 1 : 0;
    return $BACKEND;
}

# derive_sha256(%args)
# Derives one 32-byte PBKDF2-HMAC-SHA256 block through the native OpenSSL API
# when the password and salt have byte semantics compatible with the existing
# Digest::SHA implementation.
# Input: password, salt, and positive integer iterations.
# Output: lowercase 64-character digest, or undef when native execution is
# unavailable or the input cannot safely cross the XS byte boundary.
sub derive_sha256 {
    my ( $class, %args ) = @_;
    my $password = $args{password};
    my $salt = $args{salt};
    my $iterations = $args{iterations};

    return if !defined $password || ref($password);
    return if !defined $salt || ref($salt);
    return if !defined $iterations || $iterations !~ /\A\d+\z/ || $iterations < 1;
    return if $iterations > 2_147_483_647;

    my $password_bytes = "$password";
    my $salt_bytes = "$salt";
    return if !utf8::downgrade( $password_bytes, 1 );
    return if !utf8::downgrade( $salt_bytes, 1 );

    return if !native_available();
    return _xs_pbkdf2_sha256( $password_bytes, $salt_bytes, $iterations );
}

# _native_xs_available()
# Loads the shared extension lazily and asks its XS backend to load OpenSSL.
# Input: none.
# Output: true only when the extension and OpenSSL entry points are available.
sub _native_xs_available {
    require Developer::Dashboard::HtmlEscape;
    return 0 if !$Developer::Dashboard::HtmlEscape::XS_LOADED;
    return 0 if !__PACKAGE__->can('_xs_native_available');
    return _xs_native_available() ? 1 : 0;
}

1;

__END__

=head1 NAME

Developer::Dashboard::Crypto::PBKDF2 - native PBKDF2 adapter

=head1 SYNOPSIS

  my $digest = Developer::Dashboard::Crypto::PBKDF2->derive_sha256(
      password   => $password,
      salt       => $salt,
      iterations => 210_000,
  );
  $digest = $perl_implementation->() if !defined $digest;

  my $native = Developer::Dashboard::Crypto::PBKDF2->native_available;

=head1 DESCRIPTION

Two class methods over the distribution's shared XS extension, and the Perl face
is the whole face: the native entry points behind them are private and no caller
reaches them. C<derive_sha256> returns one 32-byte block as a lowercase 64-character
hex digest, or undef when the native path cannot serve this call - no compatible
system crypto library, no built extension, a password or salt that is missing,
a reference, or not representable as bytes, or an iteration count that is not a
positive integer within the native range
- which is the caller's signal to run its own explicit Perl implementation. Undef
is never a failure swallowed: a library that binds and then fails, or a native
call that errors, dies where the operator can see it. C<native_available> answers
the availability question alone, without deriving anything.

=head1 METHODS

=head2 native_available

Class method taking no arguments. Answers C<1> when the shared XS extension is
loaded, carries the native entry point, and a compatible OpenSSL C<libcrypto>
is available to it, and C<0> otherwise. The first answer is cached for the
life of the process, so later calls neither reload the extension nor probe the
library again, and nothing is derived either way. C<0> covers the extension
being absent, not every way it can be unavailable: an extension that is
present but fails to load for any other reason has its loader error rethrown
by L<Developer::Dashboard::HtmlEscape> on the first probe, so this method -
and C<derive_sha256>, which probes through it - dies with that error instead
of answering. The availability answer itself is not cached, because the probe
dies before it can be stored, but that does not make a later call a fresh
attempt: Perl keeps the failed C<require> in C<%INC>, so a later probe in the
same process dies with an attempt-to-reload error without loading the
extension again, even if it has since been repaired. Only a new process
probes the repaired extension.

  my $accelerated =
      Developer::Dashboard::Crypto::PBKDF2->native_available;
  warn "helper passwords will use the Perl PBKDF2\n" if !$accelerated;

=head2 derive_sha256

Class method taking named arguments C<password>, C<salt> and C<iterations>.
Returns one 32-byte PBKDF2-HMAC-SHA256 block as a lowercase 64-character hex
digest. It returns undef, leaving the caller to run its explicit Perl
implementation, when the native path is unavailable, when the password or salt
is undefined, a reference, or not representable as bytes, or when the
iteration count is not a digit-only string naming a positive integer no
greater than 2,147,483,647: the guard is on the spelling as well as the value,
so C<'+1'>, C<'1.0'> and a count carrying spaces all return undef although
each names a number in range, while leading zeros pass. A
native library that binds and then fails is not folded into that undef: the
failure dies where the operator can see it.

  my $digest = Developer::Dashboard::Crypto::PBKDF2->derive_sha256(
      password   => $candidate,
      salt       => $record->{salt},
      iterations => $record->{iterations},
  );
  $digest = $perl_pbkdf2->( $candidate, $record )
      if !defined $digest;

=head1 PURPOSE

This module calls OpenSSL's one-shot PBKDF2-HMAC-SHA256 implementation through
the distribution's shared XS extension. It is a narrow adapter for dashboard
helper authentication; it does not translate or accelerate arbitrary Perl
subroutines.

=head1 WHY IT EXISTS

The prior derivation called the XS HMAC function once per PBKDF2 round from a
Perl loop. A single native PBKDF2 call avoids that repeated Perl/native
boundary while retaining the existing digest, output size, and iteration
count. The portable Perl implementation remains the path when no compatible
system C<libcrypto> is available, the XS extension is not built, or input byte
semantics cannot safely cross the native boundary. Failures in an available
native PBKDF2 call remain visible.

The loader decides against the copy already in the process before it loads
anything itself. On macOS it first enumerates the process's loaded images
for a C<libcrypto> under the name that copy actually loaded under - a
system copy can arrive under its own versioned name, which neither a
symbol resolution nor a probe by the loader's usual names can see. A copy
found already loaded is the only copy the process may use: the derivation
is served from that image's own handle when its entry points resolve, and
otherwise the native path reports unavailable and the portable Perl
implementation serves. No fresh load follows on any path - a second copy
is never the remedy for an unusable first one, because two C<libcrypto>
copies in one process are the dual-load clash macOS aborts on. On macOS
an enumeration that finds no image is also a stop, not a fall-through:
the first copy can sit in dyld's delayed set, invisible to the image
list and to every probe, and a fresh load would land a second version
beside it when it materialises - so there too the native path reports
unavailable. A fresh load remains only where the platform is not macOS
and no copy is loaded at all.

=head1 WHEN TO USE

Use this module only for SHA-256 PBKDF2 derivation with scalar password/salt
values representable as Perl byte strings and a positive integer work factor.
Do not use it to reduce the iteration count or to parallelize one PBKDF2
chain; the chain is intentionally sequential.

=head1 HOW TO USE

Call C<native_available> to inspect whether the XS adapter and a compatible
OpenSSL library are available. Call C<derive_sha256> with named C<password>, C<salt>, and
C<iterations> arguments. An undefined result means the caller should execute
its explicit Perl implementation. Library-binding and native-call failures
die with a visible error rather than being hidden as fallback.

=head1 WHAT USES IT

C<Developer::Dashboard::Auth> calls this adapter when creating and verifying
PBKDF2 helper-user records. The Auth module retains the existing Digest::SHA
implementation for unsupported input and systems without libcrypto.

=head1 EXAMPLES

Example 1:

  my $digest = Developer::Dashboard::Crypto::PBKDF2->derive_sha256(
    password => $password,
    salt => $salt,
    iterations => 210_000,
  );

Derive the same stored PBKDF2-SHA256 key through OpenSSL when the adapter can
preserve the input byte semantics.

Example 2:

  if (Developer::Dashboard::Crypto::PBKDF2->native_available) {
      print "OpenSSL PBKDF2 acceleration is available\n";
  }

Check whether the current machine has a compatible native crypto library.

Example 3:

  d2 docker compose exec dev prove -Iblib/arch -Iblib/lib -Ilib -lv t/651-crypto-pbkdf2-xs.t

Run digest-parity, unsupported-Unicode, invalid-input, and missing-library tests.

=cut
