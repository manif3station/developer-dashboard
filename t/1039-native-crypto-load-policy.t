use strict;
use warnings;

use File::Spec;
use FindBin;
use Test::More;

# Item 71, the bundle half, pinned at the source in the t/13
# idiom. xlib/Native.h's dd_load_crypto() is where the product's
# XS bundle obtains OpenSSL for the PBKDF2 native backend. Its
# load policy decides whether an Auth process ends up holding
# two different libcrypto copies - the dual load macOS aborts
# on. The policy this file pins, in order:
#
#   1. Probe for a libcrypto already loaded in the process and
#      reuse it (RTLD_NOLOAD, an RTLD_DEFAULT symbol resolution,
#      or a loaded-image scan are all acceptable probes).
#   2. Only if no copy is already loaded, fall back to the
#      bare-name dlopen (and the OPENSSL_PREFIX path).
#
# Against today's source the probe assertions fail: dd_load_crypto
# goes straight to the bare-name dlopen with no already-loaded
# probe at all. The fallback assertions pass today and must keep
# passing - a fix that deleted the fallback would break every
# process that starts with no libcrypto loaded.

my $header_path = File::Spec->catfile( $FindBin::Bin, '..', 'xlib', 'Native.h' );
ok( -f $header_path, 'xlib/Native.h is present in this tree' );

my $header = do {
    open my $fh, '<', $header_path or die "read $header_path: $!";
    local $/;
    <$fh>;
};

my $start = index( $header, 'dd_load_crypto(void)' );
ok( $start >= 0, 'dd_load_crypto is defined in xlib/Native.h' );
my $rest = substr( $header, $start );
my ($body) = $rest =~ /\A(.*?)\n\}\n/s;
ok( defined $body && length $body > 0, 'the dd_load_crypto body was extracted' );
$body = '' if !defined $body;

my $probe_at = -1;
for my $token ( 'RTLD_NOLOAD', 'RTLD_DEFAULT', '_dyld_image' ) {
    my $at = index( $body, $token );
    $probe_at = $at if $at >= 0 && ( $probe_at < 0 || $at < $probe_at );
}
ok( $probe_at >= 0,
    'dd_load_crypto probes for an already-loaded libcrypto (RTLD_NOLOAD, RTLD_DEFAULT or a loaded-image scan)' );

my $bare_at = index( $body, 'dlopen(names[' );
ok( $bare_at >= 0, 'the bare-name dlopen fallback is still present in dd_load_crypto' );
ok( $probe_at >= 0 && $bare_at > $probe_at,
    'the already-loaded probe comes before the bare-name dlopen, in that order' );

like( $body, qr/EVP_sha256/, 'dd_load_crypto still resolves EVP_sha256' );
like( $body, qr/PKCS5_PBKDF2_HMAC/, 'dd_load_crypto still resolves PKCS5_PBKDF2_HMAC' );

done_testing;

__END__

=pod

=head1 NAME

t/1039-native-crypto-load-policy.t - dd_load_crypto probes already-loaded first

=head1 PURPOSE

Read xlib/Native.h and pin the load policy of the XS bundle's
crypto loader: probe for a libcrypto already loaded in the
process and reuse it before any bare-name dlopen, in that order,
with the bare-name fallback retained for processes that start
with no copy loaded.

=head1 WHY IT EXISTS

Item 71: the bundle's bare-name dlopen can land a second,
different libcrypto in a process that already holds one (through
Net::SSLeay), and can land Apple's system libcrypto by bare name
in a process that holds none - the two shapes of the dual-load
abort. The policy that removes both is a load-order fact in one
function, so it is pinned where it lives, in the t/13 idiom.

=head1 WHEN TO USE

Run whenever xlib/Native.h's crypto loading changes, whenever
the PBKDF2 native backend gains a new load path, and when
reviewing any change to how the bundle obtains OpenSSL.

=head1 HOW TO USE

    prove -v t/1039-native-crypto-load-policy.t

The file extracts the dd_load_crypto body as text and asserts
the probe's presence, its position ahead of the bare-name
dlopen, the fallback's survival, and the two symbol resolutions.

=head1 WHAT USES IT

Nothing calls this file; it is a suite test. The function it
pins, dd_load_crypto in xlib/Native.h, serves the PBKDF2 native
backend that Developer::Dashboard::Crypto::PBKDF2 probes on its
first derivation.

=head1 EXAMPLES

Against the source as written before the fix, two assertions
fail - the probe is absent, so its order cannot hold:

    not ok - dd_load_crypto probes for an already-loaded libcrypto
    not ok - the already-loaded probe comes before the bare-name dlopen

The fallback and symbol assertions pass before and after.

=cut
