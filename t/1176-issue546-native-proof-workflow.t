use strict;
use warnings FATAL => 'all';

use File::Spec;
use FindBin qw($RealBin);
use Test::More;

my $repository = File::Spec->catdir( $RealBin, File::Spec->updir );
my $workflow = File::Spec->catfile( $repository, '.github', 'workflows', 'issue-546-native-proof.yml' );
if ( !-f $workflow ) {
    fail('Issue 546 has a dedicated native proof workflow');
    done_testing();
    exit 0;
}
pass('Issue 546 has a dedicated native proof workflow');

open my $fh, '<', $workflow or die "Unable to read $workflow: $!";
my $source = do { local $/; <$fh> };
close $fh or die "Unable to close $workflow: $!";

my $manifest_skip_path = File::Spec->catfile( $repository, 'MANIFEST.SKIP' );
open my $manifest_skip_fh, '<', $manifest_skip_path or die "Unable to read $manifest_skip_path: $!";
my $manifest_skip = do { local $/; <$manifest_skip_fh> };
close $manifest_skip_fh or die "Unable to close $manifest_skip_path: $!";
like( $manifest_skip, qr/^\^t\/1176-issue546-native-proof-workflow\\\.t\$$/m,
    'the repository-only workflow contract test is excluded from MANIFEST.SKIP distributions' );

my $dist_ini_path = File::Spec->catfile( $repository, 'dist.ini' );
open my $dist_ini_fh, '<', $dist_ini_path or die "Unable to read $dist_ini_path: $!";
my $dist_ini = do { local $/; <$dist_ini_fh> };
close $dist_ini_fh or die "Unable to close $dist_ini_path: $!";
like( $dist_ini, qr/^exclude_match\s*=\s*\^t\/1176-issue546-native-proof-workflow\\\.t\$$/m,
    'the repository-only workflow contract test is excluded from dzil distributions' );

like( $source, qr/^name: Issue 546 native read-only proof$/m, 'the workflow is named for Issue 546' );
like( $source, qr/branches:\s*\n\s+- revolution/m, 'pull requests target revolution' );
like( $source, qr/^\s+workflow_dispatch:\s*$/m, 'the proof can be started manually' );
like( $source, qr/github\.head_ref\s*==\s*'codex\/issue-546'/, 'pull-request proof is scoped to the ticket branch' );
unlike( $source, qr/^  push:\s*$/m,
    'ticket branch pushes do not create a duplicate cancelled check run' );
like( $source, qr/group:\s*issue-546-native-\$\{\{\s*github\.event\.pull_request\.head\.ref\s*\|\|\s*github\.ref_name\s*\}\}/,
    'pull-request and manual runs share a stable branch concurrency key' );

for my $runner ( qw(ubuntu-24.04 ubuntu-24.04-arm macos-15 windows-2025) ) {
    like( $source, qr/runner:\s*\Q$runner\E\s*$/m, "$runner is a native proof runner" );
}

like( $source, qr/shogo82148\/actions-setup-perl\@b61fd6db748050f91bedd4d72ad5e404b5177cc0/s,
    'Unix runners use the pinned threaded Perl setup action' );
like( $source, qr/perl-version:\s*['"]?5\.40['"]?/,
    'the native Unix proof uses Perl 5.40' );
like( $source, qr/multi-thread:\s*true/,
    'the Unix proof uses threaded Perl' );
like( $source, qr/Require threaded Perl on Windows.*\$threadCheck = 'exit \$Config\{useithreads\} eq "define" \? 0 : 1'.*perl -MConfig -e \$threadCheck.*Issue 546 requires threaded Perl/s,
    'the Windows proof fails clearly if Perl cannot run the socket acceptance cases' );
like( $source, qr/cpanm --installdeps --notest \./,
    'Unix runners install declared dependencies' );
like( $source, qr/cpanm --verbose --installdeps --notest \./,
    'the Windows runner installs declared dependencies with visible diagnostics' );
like( $source, qr/make -j 10/,
    'Unix runners build the XS extension with ten jobs' );
like( $source, qr/gmake -j 10/,
    'the Windows runner builds the XS extension with ten jobs' );
like( $source, qr/prove -b -j 10 -lv t\/1175-issue546-readonly-gate\.t/,
    'every native runner executes only the Issue 546 acceptance test' );
unlike( $source, qr/prove\s+-lv\s+t(?:\s|$)/m,
    'the workflow does not run the repository-wide test suite' );
unlike( $source, qr/\b(?:qemu|docker|sbx)\b/i,
    'the proof runs natively without platform emulation' );

done_testing();

__END__

=head1 NAME

1176-issue546-native-proof-workflow.t - verify Issue 546 native proof runners

=head1 DESCRIPTION

This ticket-specific test reads the Issue 546 workflow and verifies its native
Linux amd64, Linux ARM64, macOS ARM64 and Windows AMD64 runner matrix. It checks
that pull requests are limited to the C<revolution> base and the Issue 546
branch, that the XS bundle is built, and that the workflow runs only the
read-only acceptance test with ten test jobs.

=head1 PURPOSE

Issue 546 acceptance requires native platform evidence for its HTTP and
WebSocket execution gates. A local Linux run cannot establish behaviour on the
other operating systems or architectures, so this contract keeps those proofs
on matching hosted runners and prevents silent substitution with a full-suite
or emulated job.

=head1 WHY IT EXISTS

Without this contract, a workflow edit could silently drop a native platform,
stop building the XS extension, or run a different test command while still
appearing to provide Issue 546 platform evidence. The checks make those
delivery assumptions reviewable in the source tree.

=head1 WHEN TO USE

Run this test when changing the Issue 546 native workflow, its runner matrix,
the acceptance command, or the distribution exclusions for this repository-
only contract test. The hosted workflow itself runs the companion Issue 546
acceptance test on each supported native runner.

=head1 HOW TO USE

Run the workflow-contract test from the repository root with:

    prove -Ilib -Iblib/lib -Iblib/arch t/1176-issue546-native-proof-workflow.t

=head1 WHAT USES IT

Contributors use this test to validate the workflow source before pushing a
change. The Issue 546 GitHub Actions workflow separately runs
C<t/1175-issue546-readonly-gate.t> on native Linux amd64, Linux ARM64, macOS
ARM64 and Windows AMD64 runners.

=head1 EXAMPLES

The expected runner labels are C<ubuntu-24.04>, C<ubuntu-24.04-arm>,
C<macos-15> and C<windows-2025>. Every matrix entry builds the native XS
extension before running C<t/1175-issue546-readonly-gate.t>.

=head1 DEPENDENCIES

This test uses only core C<File::Spec>, C<FindBin> and C<Test::More> modules.

=cut
