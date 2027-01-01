#!/usr/bin/env perl

use strict;
use warnings;

use Test::More;
use File::Spec;

my $path = File::Spec->catfile( 'share', 'private-cli', '_dashboard-core' );
open my $fh, '<', $path or die "Unable to read $path: $!";
my $source = do { local $/; <$fh> };
close $fh or die "Unable to close $path: $!";

my ($usage) = $source =~ /^(.*Usage: d2 web-foreground.*)$/m;
BAIL_OUT('Expected web-foreground usage line was not found')
  if !defined $usage;
like( $usage,
    qr/die "Usage: d2 web-foreground[^\"]*--starter-pid PID[^\"]*"/,
    'web-foreground usage documents the starter-pid option' );

done_testing();

__END__

=pod

=head1 NAME

1303-issue617-starter-usage.t - check the web starter command usage

=head1 DESCRIPTION

This ticket test verifies that the private web-foreground command documents
the starter-pid argument accepted by its option parser. Run it from the
repository root with C<prove -lv t/1303-issue617-starter-usage.t>.

=cut
