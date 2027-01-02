use strict;
use warnings;
use Config;

my @local_lib_paths = (
    '/home/tester/d2/elif/wt837/.perl5/lib/perl5');
my @test_lib_paths = (
    '/home/tester/d2/elif/wt837/blib/lib',
    '/home/tester/d2/elif/wt837/blib/arch');
my $separator = quotemeta($Config{path_sep});
my @inherited = grep { length $_ } split /$separator/, $ENV{PERL5LIB} // '';
my $is_test_harness = grep { $_ eq '-MTest::Harness' } @ARGV;
my @prefix = $is_test_harness ? @test_lib_paths : ();
if ($^O eq 'darwin') { require Cwd; @inherited = map { Cwd::abs_path($_) // $_ } @inherited; @local_lib_paths = map { Cwd::abs_path($_) // $_ } @local_lib_paths; @test_lib_paths = map { Cwd::abs_path($_) // $_ } @test_lib_paths; }
$ENV{PERL5LIB} = join $Config{path_sep}, @prefix, @inherited, @local_lib_paths;
my $perl = $^X;
my $status = system { $perl } $perl, @ARGV;
die "Unable to execute $perl: $!\n" if $status == -1;
die "$perl terminated by signal " . ( $status & 127 ) . "\n" if $status & 127;
exit( $status >> 8 );
__END__

=head1 NAME

.dd-perl5lib-runner.pl - portable local Perl library launcher

=head1 DESCRIPTION

Preserves inherited PERL5LIB entries before optional local::lib fallback paths, then runs the active Perl interpreter as a child process and forwards all arguments, exiting with the child's exit status. When MakeMaker invokes Test::Harness, it prepends the distribution's absolute blib/lib and blib/arch paths so subprocesses load the current build and its matching XS object. Keeping these active paths ahead of local fallbacks prevents stale XS binaries from shadowing modules compatible with the active interpreter. It is generated beside the Makefile and removed by the clean target.

=head1 EXAMPLE

  perl .dd-perl5lib-runner.pl -MModule::Name -e 'print qq(ok\n)'

=cut
