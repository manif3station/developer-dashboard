use strict;
use warnings;
use Developer::Dashboard;

my $paths = d2->paths;
print "runtime root: $paths->{runtime}\n";

my $table = d2->run( 'collector', 'list' );
my @lines = split /\n/, $table;
print "collectors:\n";
print "$_\n" for @lines[0 .. ($#lines < 3 ? $#lines : 3)];
