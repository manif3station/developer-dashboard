use strict;
use warnings FATAL => 'all';

use File::Spec;
use FindBin qw($RealBin);
use Test::More;

my $repository = File::Spec->catdir( $RealBin, File::Spec->updir );
my $workflow = File::Spec->catfile( $repository, '.github', 'workflows', 'issue-772-native-platform-tests.yml' );
ok( -f $workflow, 'Issue 772 has a dedicated native-platform workflow' );

open my $fh, '<', $workflow or die "Unable to read $workflow: $!";
my $source = do { local $/; <$fh> };
close $fh or die "Unable to close $workflow: $!";

for my $runner ( qw(ubuntu-24.04 ubuntu-24.04-arm macos-15 windows-2025) ) {
    like( $source, qr/^\s+os:\s*\Q$runner\E\s*$/m, "$runner is a native test runner" );
}

like( $source, qr/^\s+arch:\s*X64\s*$/m, 'the Linux amd64 and Windows jobs assert x64 runner architecture' );
like( $source, qr/^\s+arch:\s*ARM64\s*$/m, 'the Linux ARM64 and macOS jobs assert arm64 runner architecture' );
like( $source, qr/RUNNER_ARCH.*EXPECTED_ARCH|EXPECTED_ARCH.*RUNNER_ARCH/s, 'each job rejects a runner with the wrong native architecture' );
like( $source, qr/issue-772[^\n]*native/s, 'the workflow is scoped to Issue 772' );
like( $source, qr/actions\/checkout\@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7\.0\.1/, 'checkout uses a Node 24 action release' );
like( $source, qr/- name: Set up Perl and install test dependencies on Unix\n\s+if: runner\.os != 'Windows'\n\s+uses: shogo82148\/actions-setup-perl\@/s, 'the Perl setup action is limited to Unix runners' );
like( $source, qr/- name: Install test dependencies on Windows\n\s+if: runner\.os == 'Windows'\n\s+shell: pwsh\n\s+env:\n\s+PERL_MM_USE_DEFAULT: '1'\n\s+run:\s*\|\n.*EXPATINCPATH.*EXPATLIBPATH.*c\\bin.*cpanm --verbose --installdeps --notest \./s, 'Windows configures the runner Strawberry Expat paths and installs declared dependencies' );
like( $source, qr/prove\s+-b\s+-lv\s+t\/99-pageruntime-coverage\.t\s+t\/12-legacy-helper-coverage\.t/, 'the workflow runs only the two Issue 772 test files' );
like( $source, qr/- name: Run Issue 772 focused tests on Windows\n\s+if: runner\.os == 'Windows'\n\s+shell: pwsh\n\s+run:\s*\|\n\s+\$perlBin = Split-Path \(Get-Command perl\)\.Source -Parent\n\s+\$perlRoot = Split-Path \$perlBin -Parent\n\s+\$siteLib = Join-Path \$perlRoot 'site\\lib'\n\s+\$env:PERL5LIB = \$siteLib \+ ';' \+ \$env:PERL5LIB\n\s+\$env:PERL5OPT = "-I\$siteLib" .*perl -MSocket -e .*2\.041.*prove -b -lv t\/99-pageruntime-coverage\.t t\/12-legacy-helper-coverage\.t/s, 'Windows and child workers load the installed Strawberry Socket dependency before the focused tests' );
like( $source, qr/- name: Build the native XS extension on Windows\n\s+if: runner\.os == 'Windows'\n\s+shell: pwsh\n\s+run:\s*\|\n\s+\$perlBin = Split-Path \(Get-Command perl\)\.Source -Parent\n\s+\$strawberryRoot = Split-Path \(Split-Path \$perlBin -Parent\) -Parent\n\s+\$strawberryBin = Join-Path \$strawberryRoot 'c\\bin'\n\s+\$env:PATH = \$strawberryBin \+ ';' \+ \$env:PATH\n\s+\$gccPath = \(Get-Command gcc\)\.Source\n\s+if \(-not \$gccPath\.StartsWith\(\$strawberryBin, \[StringComparison\]::OrdinalIgnoreCase\)\)/s, 'Windows builds XS with the compiler shipped beside its Strawberry Perl libraries' );
like( $source, qr/\$gmakePath = \(Get-Command gmake\)\.Source.*gmake -j10/s, 'Windows builds XS with Strawberry gmake after selecting its toolchain' );
unlike( $source, qr/prove\s+-lv\s+t(?:\s|$)/m, 'the workflow does not run the full test suite' );
like( $source, qr/(?:make|dmake)(?:\s+-j\d+)?\s*$/m, 'the workflow builds the XS extension before running tests' );
unlike( $source, qr/\b(?:qemu|docker|sbx)\b/i, 'the workflow does not simulate another platform' );
like( $source, qr/branches:\s*\[\s*revolution\s*\]/, 'pull requests target the revolution branch' );
like( $source, qr/branches:\s*\[\s*codex\/issue-772\s*\]/, 'push runs are scoped to codex/issue-772' );

done_testing();

__END__

=head1 NAME

1273-issue772-native-platform-workflow.t - verify native Issue 772 test runners

=head1 DESCRIPTION

This ticket-specific test reads the Issue 772 GitHub Actions workflow and
checks that it uses the required native Linux amd64, Linux ARM64, macOS and
Windows runners. It checks the architecture guard, selected test files,
compiled XS build, pull request base and source branch, and absence of a
simulator-based runner.

=head1 PURPOSE

Issue 772 requires whole-file proofs on four operating-system and architecture
legs. The local Docker host cannot execute ARM64 containers, so the proofs must
come from GitHub-hosted runners that match each target natively. This test
keeps the workflow from silently switching back to emulation or the full
repository suite.

=head1 USAGE

Run this test from the repository root with:

    prove -Ilib -Iblib/lib -Iblib/arch t/1273-issue772-native-platform-workflow.t

=head1 EXAMPLES

The expected Linux runner labels are C<ubuntu-24.04> for x64 and
C<ubuntu-24.04-arm> for ARM64. The expected macOS runner is C<macos-15>, and
the Windows runner is C<windows-2025>. Every matrix entry also asserts its
architecture before building the XS extension and running C<t/99> and C<t/12>.

=head1 DEPENDENCIES

This test uses only core C<File::Spec>, C<FindBin> and C<Test::More> modules.

=cut
