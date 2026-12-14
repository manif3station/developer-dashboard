# Issue 399 pins: the coverage-gate stub fixtures run on native Windows.
#
# The stub fixtures in t/1133, t/148 and t/149 build PATH with the Unix
# separator and write extensionless shebang stubs, so on a native Windows
# host with Devel::Cover installed the stubs cannot be invoked: the PATH
# entry is malformed and Windows cannot execute an extensionless script
# launched by bare name through the gate's system(@command). The team's
# Windows boxes carry no Devel::Cover by design, so no current leg reaches
# the failure; the defect is latent and conditional, staged by Amara from
# a CodeRabbit Minor on PR 396 and ticketed as issue 399.
#
# These pins are a platform-aware construction read, the evidence shape
# the ticket's acceptance names: they read the three fixtures' sources
# and hold each one to the portable construction - every PATH and
# PERL5LIB join goes through $Config::Config{path_sep} with no literal
# colon join standing, and the stub builder writes a launchable .bat
# twin beside each stub for MSWin32 (the gate launches through system(),
# which hands a .bat to cmd and waits - the t/07 javac.bat precedent).
# On Unix the construction is inert: path_sep is the colon and the twins
# are files the Unix launch never touches, so the three fixtures must
# also keep passing whole unchanged - that half is their own runs.

use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use Test::More;

# Purpose: read one fixture's whole source.
# Input: the fixture's file name under t/.
# Output: its source text; dies if it cannot be read.
sub fixture_source {
    my ($name) = @_;

    my $path = File::Spec->catfile( $Bin, $name );
    open my $handle, '<', $path or die "cannot read $path: $!";
    my $source = do { local $/; <$handle> };
    close $handle or die "cannot close $path: $!";

    return defined $source ? $source : '';
}

# Purpose: cut one named sub's body out of a fixture's source, so a pin
# can hold the stub builder itself and not a stray mention elsewhere.
# Input: the source text and the sub's name.
# Output: the sub's text, or an empty string when the sub is absent.
sub sub_body {
    my ( $source, $name ) = @_;

    return $1 if $source =~ /(sub \Q$name\E \{.*?\n\}\n)/s;
    return '';
}

my %fixture = (
    '1133' => '1133-coverage-gate-default-jobs.t',
    '148'  => '148-coverage-gate-entrypoint.t',
    '149'  => '149-coverage-gate-moving-target.t',
);

for my $key ( sort keys %fixture ) {
    my $source = fixture_source( $fixture{$key} );

    ok(
        $source !~ /':'\s*\.\s*\$ENV\{(?:PATH|PERL5LIB)\}/,
        "t/$key joins no PATH or PERL5LIB value with a literal colon"
    );

    ok(
        $source =~ /\$Config::Config\{path_sep\}/
          && $source =~ /(?:\.\s*\$Config::Config\{path_sep\}|\$Config::Config\{path_sep\}\s*\.)/,
        "t/$key builds its PATH join through \$Config::Config{path_sep}"
    );

    # The twin write must live where the stubs are built: inside
    # build_stub_path for t/1133 and t/148. t/149's _write_stub is a
    # generic writer called with each stub's path and body, so its twin
    # may stand inside the writer or at its call sites - file scope.
    my $scope =
      $key eq '149'
      ? $source
      : sub_body( $source, 'build_stub_path' );

    ok(
        $scope =~ /MSWin32/ && $scope =~ /\.bat/,
        "t/$key writes a .bat twin beside each stub for MSWin32"
    );
}

done_testing();

__END__

=head1 NAME

t/1136-coverage-gate-fixture-windows.t - pins for the coverage-gate stub fixtures on native Windows

=head1 PURPOSE

Holds the three coverage-gate stub fixtures (t/1133, t/148, t/149) to the
portable construction issue 399 requires: platform-separator PATH and
PERL5LIB joins, and launchable .bat stub twins for native Windows,
evidenced by a construction read of the fixtures' sources.

=cut
