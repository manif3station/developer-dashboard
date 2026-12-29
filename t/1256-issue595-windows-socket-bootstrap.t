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
like( $workflow_text, qr/\$Config\{sitearchexp\}.*\$Config\{sitelib\}/s,
    'the Windows setup prepends both configured site architecture and site library paths' );
like( $workflow_text,
    qr/perl\s+-MSocket\s+-e\s+['"][^\r\n]*Socket::inet_aton\s*\(/,
    'the Windows preflight calls an XS-backed Socket operation before running pins' );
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
platform pins. It requires both Perl's configured site architecture and site
library locations to lead module resolution, then checks that the workflow
executes an XS-backed Socket operation before the application pins run.

=head1 WHY THIS TEST EXISTS

The Windows dependency installer can put a newer Socket.pm in the site
library while DynaLoader finds Strawberry Perl's older core native extension.
Checking only that Socket.pm loads misses this mismatch because the native
extension may be loaded lazily. A real C<Socket::inet_aton> call verifies the
module and XS bootstrap work together before application tests use sockets.

=head1 WHEN TO USE IT

Run this test when changing the Issue 595 native-pins workflow or its Windows
dependency setup. It is a ticket-specific source check and does not replace the
native Windows service pin.

=head1 HOW TO USE IT

From the repository root, run:

  prove -lv t/1256-issue595-windows-socket-bootstrap.t

The test reads C<.github/workflows/issue-595-native-pins.yml> and checks that
the Windows setup exposes site architecture and site library paths together,
executes an XS-backed Socket operation, runs portable Issue 595 pins, and
propagates a failing test exit status to Actions.

=head1 EXAMPLES

Run the focused regression test after editing the workflow:

  prove -lv t/1256-issue595-windows-socket-bootstrap.t

Run it with the related public service test when changing Windows startup:

  prove -lv t/1251-issue595-public-serve-identity.t t/1256-issue595-windows-socket-bootstrap.t

=head1 IMPLEMENTATION

The test reads the workflow as text and checks the Socket bootstrap contract.
It does not execute PowerShell, install modules, or contact CPAN.

=head1 USED BY

The Issue 595 native-pins workflow runs the public service identity pin on
Windows. This source regression test protects that workflow's dependency setup
from a Socket module/native-extension mismatch.

=cut
