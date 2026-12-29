#!/usr/bin/env perl

use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use Test::More tests => 5;

my $repo_root = File::Spec->catdir( $Bin, '..' );
my $workflow = File::Spec->catfile( $repo_root, '.github', 'workflows', 'issue-595-native-pins.yml' );
open my $workflow_fh, '<', $workflow or die "cannot read $workflow: $!";
local $/;
my $workflow_text = <$workflow_fh>;
close $workflow_fh or die "cannot close $workflow: $!";

unlike( $workflow_text, qr/\bcpanm\s+--reinstall\b[^\r\n]*\bSocket\b/i,
    'the Windows pin does not reinstall Strawberry Perl Socket independently' );
unlike( $workflow_text, qr/\$Socket::VERSION\s*<\s*2\.041/,
    'the Windows pin accepts Strawberry Perl bundled Socket 2.040' );
like( $workflow_text, qr/perl\s+-MSocket\s+-e\s+['"]print\s+"Socket\s+\$Socket::VERSION\s+loaded/i,
    'the Windows pin still verifies that the bundled Socket module loads' );
like( $workflow_text,
    qr/name: Run portable Issue 595 pins on Windows\s+if: runner\.os == 'Windows'\s+shell: pwsh\s+run:\s+\|\s+prove -j 10 -blv/s,
    'the Windows job runs portable Issue 595 pin tests after the native build' );
like( $workflow_text, qr/if \(\$LASTEXITCODE -ne 0\) \{ throw 'Windows Issue 595 pin tests failed' \}/,
    'a failed Windows pin run fails the workflow step' );

__END__

=head1 NAME

1256-issue595-windows-socket-bootstrap.t - protect the native Socket bootstrap

=head1 PURPOSE

This test protects the Windows dependency setup used by the Issue 595 native
platform pins. It prevents the workflow from replacing Strawberry Perl's
bundled Socket module with a separately installed Perl module and checks that
the workflow verifies the bundled module can load.

=head1 WHY THIS TEST EXISTS

Strawberry Perl ships Socket with a native extension built for its own Perl
bootstrap. Reinstalling only the Perl module can pair Socket 2.043 with a
bootstrap expecting 2.040, which prevents application modules that use
C<Socket> from loading. The dashboard only uses Socket APIs available in the
bundled version, so installation must preserve the matching module and native
extension.

=head1 WHEN TO USE IT

Run this test when changing the Issue 595 native-pins workflow or its Windows
dependency setup. It is a ticket-specific source check and does not replace the
native Windows service pin.

=head1 HOW TO USE IT

From the repository root, run:

  prove -lv t/1256-issue595-windows-socket-bootstrap.t

The test reads C<.github/workflows/issue-595-native-pins.yml> and fails if the
Windows setup reinstalls Socket or requires a version newer than Strawberry
Perl's bundled 2.040. It also requires a load check for the bundled module and
checks that the Windows job runs portable Issue 595 pins with a failing exit
status propagated to Actions.

=head1 EXAMPLES

Run the focused regression test after editing the workflow:

  prove -lv t/1256-issue595-windows-socket-bootstrap.t

Run it with the related public service test when changing Windows startup:

  prove -lv t/1251-issue595-public-serve-identity.t t/1256-issue595-windows-socket-bootstrap.t

=head1 IMPLEMENTATION

The test reads the workflow as text and checks only the Socket bootstrap
contract. It does not execute PowerShell, install modules, or contact CPAN.

=head1 USED BY

The Issue 595 native-pins workflow runs the public service identity pin on
Windows. This source regression test protects that workflow's dependency setup
from a Socket module/native-extension mismatch.

=cut
