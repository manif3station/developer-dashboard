#!/usr/bin/env perl

use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use Test::More tests => 7;

my $repo_root = File::Spec->catdir( $Bin, '..' );
my $workflow = File::Spec->catfile( $repo_root, '.github', 'workflows', 'issue-595-native-pins.yml' );
open my $workflow_fh, '<', $workflow or die "cannot read $workflow: $!";
local $/;
my $workflow_text = <$workflow_fh>;
close $workflow_fh or die "cannot close $workflow: $!";

unlike( $workflow_text, qr/\bcpanm\s+--reinstall\b[^\r\n]*\bSocket\b/i,
    'the Windows pin does not reinstall Strawberry Perl Socket independently' );
like( $workflow_text, qr/\$Config\{sitearchexp\}.*\$Config\{sitelib\}/s,
    'the Windows setup considers both configured site architecture and site library paths' );
like( $workflow_text, qr/my %seen;.*\$seen\{lc \$_\}\+\+/s,
    'the Windows setup removes duplicate site paths case-insensitively' );
like( $workflow_text,
    qr/perl\s+-MConfig\s+-MDynaLoader\s+-MIO::Socket::INET\s+-MSocket\s+-e\s+['"][^\r\n]*IO::Socket::INET->new\s*\(\s*LocalAddr\s*=>\s*["']127\.0\.0\.1["'][^\r\n]*Listen\s*=>\s*1/s,
    'the Windows preflight opens and listens on a real loopback socket before running pins' );
like( $workflow_text, qr/\@DynaLoader::dl_shared_objects.*Socket XS=\$xs/s,
    'the Windows preflight reports the Socket XS object loaded by DynaLoader' );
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
binds an XS-backed loopback listener before the application pins run.

=head1 WHY THIS TEST EXISTS

The Windows dependency installer can select a Socket.pm and native XS pair
that loads but fails when a real listener is created. The preflight places
configured site architecture and library paths on
C<PERL5LIB>, removes case-insensitive duplicate paths, reports the resolved
Socket.pm and the loaded Socket shared object recorded by DynaLoader, then
binds and listens on loopback before closing the socket. This catches native
socket setup failures before the application pins run and prints the paths
needed to diagnose them.

=head1 WHEN TO USE IT

Run this test when changing the Issue 595 native-pins workflow or its Windows
dependency setup. It is a ticket-specific source check and does not replace the
native Windows service pin.

=head1 HOW TO USE IT

From the repository root, run:

  prove -lv t/1256-issue595-windows-socket-bootstrap.t

The test reads C<.github/workflows/issue-595-native-pins.yml> and checks that
the Windows setup considers both site paths without duplicating equivalent
entries, reports Socket.pm and its loaded native XS object, opens a loopback
listener, runs portable Issue 595 pins, and
propagates a failing test exit status to Actions.

=head1 EXAMPLES

Run the focused regression test after editing the workflow:

  prove -lv t/1256-issue595-windows-socket-bootstrap.t

Run it with the related public service test when changing Windows startup:

  prove -lv t/1251-issue595-public-serve-identity.t t/1256-issue595-windows-socket-bootstrap.t

=head1 IMPLEMENTATION

The test reads the workflow as text and checks the Socket bootstrap contract.
It does not execute PowerShell, install modules, or contact CPAN. The Windows
workflow performs the runtime bind/listen preflight and includes its resolved
module and loaded native extension paths in visible diagnostics.

=head1 USED BY

The Issue 595 native-pins workflow runs the public service identity pin on
Windows. This source regression test protects that workflow's dependency setup
from a Socket module/native-extension mismatch.

=cut
