use strict;
use warnings;

use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, '..', 'lib' );
use Test::More;

# Item 71, the bundle half, pinned behaviourally: with a
# libcrypto already loaded in the process (Net::SSLeay's, through
# IO::Socket::SSL), a PBKDF2 derivation through the native
# adapter must leave the process holding exactly ONE libcrypto
# image, and the derivation must be correct.
#
# The Linux triviality, stated plainly so nobody mistakes where
# this bites: on Linux the loader dedupes by soname, so the
# bundle's bare-name dlopen resolves to the image SSLeay already
# loaded and the count is one today as well. On macOS the linked
# copy and the bare-name find can be two different images, which
# is where this pin fails before the fix and passes after it.
# Here it guards the derivation's correctness under a pre-loaded
# crypto library and the one-image invariant on the leg the team
# can run.

plan skip_all => 'the one-image check reads /proc/self/maps, which this platform does not provide'
  if !-f '/proc/self/maps';

require IO::Socket::SSL;
require Developer::Dashboard::Crypto::PBKDF2;

my $derived = Developer::Dashboard::Crypto::PBKDF2->derive_sha256(
    password   => 'password',
    salt       => 'salt',
    iterations => 1,
);
is( $derived, '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
    'PBKDF2-HMAC-SHA256 derivation is correct with a libcrypto already loaded' );

my %images;
{
    open my $fh, '<', '/proc/self/maps' or die "read /proc/self/maps: $!";
    while ( my $line = <$fh> ) {
        my ($path) = $line =~ /\s(\/\S*libcrypto\S*)$/;
        next if !defined $path;
        my $resolved = readlink $path;
        $images{ defined $resolved ? $resolved : $path } = 1;
    }
    close $fh;
}
ok( scalar keys %images >= 1, 'a libcrypto image is loaded in this process' );
is( scalar keys %images, 1, 'exactly one libcrypto image is loaded after the derivation' )
  or diag( 'libcrypto images: ' . join( ', ', sort keys %images ) );

done_testing;

__END__

=pod

=head1 NAME

1040-pbkdf2-preloaded-crypto.t - pin one libcrypto image across a pre-loaded derivation

=head1 PURPOSE

Load Net::SSLeay's libcrypto first, derive through the PBKDF2
native adapter, and assert the process still holds exactly one
libcrypto image and the derivation matches the known
PBKDF2-HMAC-SHA256 vector.

=head1 WHY THIS TEST EXISTS

Item 71: the dual-libcrypto abort needs two different crypto
images in one process. The behavioural half of the remedy is
that a derivation performed with a copy already loaded never
adds a second one. On Linux the loader's soname dedupe makes
that true today; on macOS it is the failing case the bundle fix
removes. The pin states this in its own text so the Linux green
is never mistaken for the defect being unreachable.

=head1 OWNER

Developer Dashboard test suite (t/).

=head1 SEE ALSO

t/1039-native-crypto-load-policy.t for the source half of this
pin; t/1037-auth-load-path.t for the core load path;
t/1025-auth-legacy-rehash.t for the Auth derivation in use.

=cut
