use strict;
use warnings FATAL => 'all';

use File::Spec;
use FindBin qw($RealBin);
use Test::More;
use YAML::XS qw(LoadFile);

my $repository = File::Spec->catdir( $RealBin, File::Spec->updir );
my $config = LoadFile( File::Spec->catfile( $repository, '.coderabbit.yaml' ) );

is_deeply(
    $config->{reviews}{auto_review}{base_branches},
    ['^revolution$'],
    'CodeRabbit auto reviews the Platform Stop integration branch only',
);
is(
    $config->{reviews}{auto_review}{drafts},
    1,
    'CodeRabbit keeps review enabled for draft pull requests',
);

done_testing();

__END__

=head1 NAME

1272-issue772-coderabbit-revolution-review.t - protect CodeRabbit review of the Stop integration branch

=head1 DESCRIPTION

This test reads the repository CodeRabbit YAML and checks that pull requests
targeting the Platform Stop integration branch receive automatic review.
It protects the explicit branch opt-in used because CodeRabbit's default
review scope is the repository's primary branch.

=head1 PURPOSE

Issue 772 moves its pull request to the dedicated C<revolution> integration
branch. CodeRabbit reported that it does not review that base branch unless
the branch is listed in C<reviews.auto_review.base_branches>. This test keeps
the narrow branch setting and the existing draft review setting in place.

=head1 USAGE

Run this ticket-specific check with:

    prove -Ilib -Iblib/lib -Iblib/arch t/1272-issue772-coderabbit-revolution-review.t

=head1 EXAMPLES

The configured regular expression C<^revolution$> matches only the branch
named C<revolution>. The draft setting remains true so open draft pull
requests can still receive CodeRabbit feedback.

=head1 DEPENDENCIES

This test uses L<Test::More> for assertions and L<YAML::XS> to parse the
repository configuration.

=cut
