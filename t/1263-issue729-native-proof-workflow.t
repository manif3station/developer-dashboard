use strict;
use warnings FATAL => 'all';

use File::Spec;
use FindBin qw($RealBin);
use Test::More;

my $repository = File::Spec->catdir( $RealBin, File::Spec->updir );
my $workflow = File::Spec->catfile( $repository, '.github', 'workflows', 'issue-729-native-proof.yml' );
ok( -f $workflow, 'Issue 729 has a dedicated native proof workflow' );

open my $fh, '<', $workflow or die "Unable to read $workflow: $!";
my $source = do { local $/; <$fh> };
close $fh or die "Unable to close $workflow: $!";

my $manifest_skip = File::Spec->catfile( $repository, 'MANIFEST.SKIP' );
open my $skip_fh, '<', $manifest_skip or die "Unable to read $manifest_skip: $!";
my $skip_source = do { local $/; <$skip_fh> };
close $skip_fh or die "Unable to close $manifest_skip: $!";
my @skip_pattern = grep { length } split /\R/, $skip_source;
ok(
    ( scalar grep { 't/1263-issue729-native-proof-workflow.t' =~ $_ } @skip_pattern ),
    'MANIFEST.SKIP excludes the workflow-only test from MakeMaker tarballs',
);

for my $runner ( qw(ubuntu-24.04 ubuntu-24.04-arm macos-15 windows-2025) ) {
    like( $source, qr/^\s+runner:\s*\Q$runner\E\s*$/m, "$runner is a native proof runner" );
}

for my $architecture ( qw(X64 ARM64) ) {
    like( $source, qr/^\s+arch:\s*\Q$architecture\E\s*$/m, "$architecture architecture is declared" );
}

like( $source, qr/RUNNER_ARCH.*EXPECTED_ARCH|EXPECTED_ARCH.*RUNNER_ARCH/s,
    'each matrix job verifies the native runner architecture' );
like( $source, qr/github\.event\.pull_request\.head\.ref\s*==\s*'codex\/issue-729'/,
    'the pull request source branch is admitted explicitly' );
unlike( $source, qr/^\s*push:\s*$/m,
    'pull-request updates run one proof matrix without a competing push workflow' );
like( $source, qr/enable-modules-cache:\s*false/,
    'the Perl setup action does not enable a cache without a configured path' );
like( $source,
    qr/uses:\s*shogo82148\/actions-setup-perl\@5ea674d4659deeadfc66a192e90a239404c012f2\s+#\s*v1\.44\.6/,
    'the Unix proof uses the verified v1.44.6 commit rather than the annotated v1 tag object' );
like( $source,
    qr/- name: Verify threaded Perl and build XS on Windows\n\s+if: runner\.os == 'Windows'\n\s+shell: pwsh\n\s+run:\s*\|\n.*\$siteLib = Join-Path \$perlRoot 'site\\lib'.*PERL5LIB=.*PERL5OPT=.*GITHUB_ENV/s,
    'Windows child processes load the installed Strawberry site modules before tests' );
like( $source, qr/\$env:PERL5OPT = "-I\$siteLib -MSocket"/,
    'Windows preloads Socket from the matching site module and XS before helper bootstrap' );
like( $source,
    qr/perl -MConfig -e [^\n]+\n\s+if \(\$LASTEXITCODE -ne 0\) \{ throw 'Windows threaded Perl verification failed' \}/,
    'Windows fails the native proof immediately when threaded Perl verification fails' );
like( $source, qr/prove\s+-j\s+10\s+-b\s+-lv\s+t\/1262-issue729-ws-serving-port\.t/,
    'the workflow runs only the Issue 729 handshake pin with ten workers' );
unlike( $source, qr/\b(?:qemu|docker|sbx|simulation)\b/i,
    'the workflow uses native runners without emulation' );
like( $source, qr/branches:\s*\[\s*revolution\s*\]/,
    'pull requests targeting revolution trigger the proof workflow' );

open my $self_fh, '<', __FILE__ or die "Unable to read test documentation: $!";
my $self_source = do { local $/; <$self_fh> };
close $self_fh or die "Unable to close test documentation: $!";
my ($documentation) = $self_source =~ /^__END__\R(.*)\z/ms;
die "Unable to locate test POD\n" if !defined $documentation;
unlike( $documentation, qr/pull request and push branch/,
    'the test POD does not claim that pushes trigger this workflow' );

done_testing();

__END__

=head1 NAME

1263-issue729-native-proof-workflow.t - verify native Issue 729 proof legs

=head1 DESCRIPTION

This repository-only test reads the Issue 729 GitHub Actions workflow and
checks that each proof runs on the expected native operating system and
architecture. It also protects the codename pull request source-branch guard,
the focused test command, strict Windows threaded-Perl verification, the prohibition on emulated runners, and the
MakeMaker exclusion that keeps this workflow-only test out of release
tarballs where its workflow input is not packaged.

=head1 PURPOSE

Issue 729 requires the real WebSocket handshake pin to be judged on Linux
AMD64, Linux ARM64, macOS ARM64 and Windows AMD64. Without a workflow contract
pin, the proof could silently disappear, run only on one platform, or use
simulation instead of a native runner.

=head1 WHEN TO USE

Run this test when changing the Issue 729 native proof workflow or its branch
admission, runner matrix, architecture checks, selected test command or
release exclusion.

=head1 HOW TO USE

From the repository root, run:

    prove -Ilib -Iblib/lib -Iblib/arch t/1263-issue729-native-proof-workflow.t

The workflow itself runs only C<t/1262-issue729-ws-serving-port.t> on its four
native matrix legs.

=head1 WHAT USES IT

Maintainers use this test to review workflow edits. It uses core
C<File::Spec>, C<FindBin> and C<Test::More>, and reads the workflow and
C<MANIFEST.SKIP> files from the repository checkout.

=head1 EXAMPLES

The workflow runner labels are C<ubuntu-24.04>, C<ubuntu-24.04-arm>,
C<macos-15> and C<windows-2025>. The selected native test command is
C<prove -j 10 -b -lv t/1262-issue729-ws-serving-port.t>; the workflow
admits pull requests from C<codex/issue-729> that target C<revolution>.
Pushes do not trigger this workflow. C<MANIFEST.SKIP> excludes this test from
MakeMaker tarballs because those tarballs do not contain the workflow input.

=head1 INPUTS

No command-line arguments are read. The inputs are
C<.github/workflows/issue-729-native-proof.yml> and the repository's
C<MANIFEST.SKIP> file.

=head1 OUTPUT

The test reports one assertion for the MakeMaker exclusion and one for each
runner, architecture value, native architecture guard, branch admission,
Windows threaded-Perl failure guard, selected test command, absence of emulation and target branch. It exits
non-zero if a contract is missing.

=cut
