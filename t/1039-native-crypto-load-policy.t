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

# Item 75 extension. The item 71 probe above is blind to the
# first copy this fleet actually meets: on the Mac node the copy
# already in the process is a system libcrypto loaded under its
# own versioned name (libcrypto.46.dylib, arriving with
# libssl.48 in the ordinary load graph), which neither a
# bare-name RTLD_NOLOAD probe ("libcrypto.3.dylib" - a name no
# loaded image carries) nor an RTLD_DEFAULT resolution can see.
# The fall-through then loads libcrypto.35.dylib, a different
# version of the same system library, and the pair aborts the
# process. The policy these assertions pin, in order:
#
#   3. Enumerate the loaded images (the dyld image list) to find
#      a libcrypto by the name it actually loaded under, before
#      any fresh load.
#   4. If an image is already loaded, no fresh load follows on
#      any path: service comes from that image's own handle, or
#      the native path reports unavailable - a second copy is
#      never the remedy for an unusable first one.
#   5. The fresh load remains for the no-image case (assertion 2
#      above and the guard below).
#
# Against the master source the enumeration assertions fail:
# dd_load_crypto never looks at the loaded-image list at all.

my $enum_at       = index( $body, '_dyld_get_image_name' );
my $enum_count_at = index( $body, '_dyld_image_count' );
ok( $enum_at >= 0 && $enum_count_at >= 0,
    'dd_load_crypto enumerates the loaded images to find a libcrypto by its real name' );

# The first fresh load: a dlopen of a crypto name without
# RTLD_NOLOAD - the bare-name load, or the OPENSSL_PREFIX path.
my $fresh_at = -1;
while ( $body =~ /dlopen\(\s*(?:names\[index\]|path)\s*,[^)]*\)/gs ) {
    next if $& =~ /RTLD_NOLOAD/;
    $fresh_at = $-[0];
    last;
}
ok( $fresh_at >= 0,
    'the fresh dlopen is retained in dd_load_crypto for the no-image case' );
ok( $enum_at >= 0 && $fresh_at > $enum_at,
    'the loaded-image enumeration comes before any fresh dlopen, in that order' );

my $between = ( $enum_at >= 0 && $fresh_at > $enum_at )
  ? substr( $body, $enum_at, $fresh_at - $enum_at )
  : '';
ok( $between =~ /\bif\b/ && $between =~ /\breturn\b/,
    'a loaded image can end dd_load_crypto without loading: a conditional return stands between the enumeration and the fresh load' );

ok( $body =~ /dlopen\(\s*(?!names\[)(?!path\b)[A-Za-z_][A-Za-z0-9_]*\s*,[^)]*RTLD_NOLOAD/s,
    'an already-loaded image is opened by its own handle (a RTLD_NOLOAD dlopen of the enumerated name, not of a guessed one)' );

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
with no copy loaded. The item 75 extension pins the stronger
form the Mac node required: the loaded images are enumerated
so a copy is found by the name it actually loaded under, a
loaded copy vetoes any fresh load (service from its own
handle, or the native path reports unavailable), and the fresh
load remains only for the no-image case.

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
