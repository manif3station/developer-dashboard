package Local::IncSuspectDump;

use strict;
use warnings;

# Loaded into a child perl through PERL5OPT (-MLocal::IncSuspectDump)
# by t/1037-auth-load-path.t. At process exit it appends the loaded
# modules that match the libcrypto clash surface (the SSL stack and
# the web stack) to the file named by DD_INC_DUMP, one per line,
# prefixed with the process's own $0. A process that loaded none of
# them appends nothing. The point is evidence: which processes in a
# command's chain carried a module they did not need.

my @SUSPECTS = (
    'IO/Socket/SSL.pm',
    'Net/SSLeay.pm',
    'Dancer2.pm',
    'Developer/Dashboard/Web/App.pm',
    'Developer/Dashboard/Web/Server.pm',
);

END {
    my $dump = $ENV{DD_INC_DUMP};
    return if !defined $dump || $dump eq '';
    my @found = grep { $INC{$_} } @SUSPECTS;
    return if !@found;
    if ( open my $fh, '>>', $dump ) {
        print {$fh} "$_\t$0\n" for @found;
        close $fh;
    }
}

1;
