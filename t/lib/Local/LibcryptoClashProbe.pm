package Local::LibcryptoClashProbe;

use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Spec;

# Detection for the dual-libcrypto abort family (item 71): on an
# affected machine a process that loads the Auth chain can die with
# signal 6 (SIGABRT) after printing Apple's "perl is loading
# libcrypto in an unsafe way" warning. A test file that loads the
# Auth chain cannot report that failure itself - it dies first -
# so the detection runs in a probe child and classifies the result.
#
# classify() is the pure decision, kept separate so it can be
# pinned both ways against fixture results:
#   'affected' - the clash signature is present: the unsafe-load
#                warning on stderr, or death by signal 6.
#   'clean'    - the child completed with no signature.
#   'error'    - the child failed some other way (an ordinary die,
#                a missing module). That is a real failure, NOT a
#                skip reason: the gate must not mask it.
#
# auth_chain_affected() runs the live probe: a child perl loading
# exactly the Auth chain the gated files load, under the same @INC
# the caller runs with. It returns true only for 'affected'.

my $WARNING_PATTERN = qr/loading libcrypto in an unsafe way/;

sub classify {
    my $class = shift;
    my (%result) = @_;
    my $stderr = defined $result{stderr} ? $result{stderr} : '';
    my $signal = $result{signal} || 0;
    return 'affected' if $stderr =~ $WARNING_PATTERN;
    return 'affected' if $signal == 6;
    return 'clean'    if ( $result{exit} || 0 ) == 0;
    return 'error';
}

sub run_child {
    my ( $class, @command ) = @_;
    my $status;
    my ( $stdout, $stderr ) = capture { $status = system @command };
    return {
        stdout => $stdout,
        stderr => $stderr,
        exit   => $status >> 8,
        signal => $status & 127,
    };
}

sub probe_child {
    my ( $class, @command ) = @_;
    my $result = $class->run_child(@command);
    return $class->classify( %{$result} );
}

sub auth_chain_affected {
    my ($class) = @_;
    my @inc = grep { defined && -d } @INC;
    my @command = (
        $^X, ( map { "-I$_" } @inc ),
        '-e',
        'use Developer::Dashboard::Auth; use Developer::Dashboard::FileRegistry;'
          . ' use Developer::Dashboard::JSON qw(json_encode json_decode);'
          . ' use Developer::Dashboard::PathRegistry; print qq{probe-ok\n};',
    );
    return $class->probe_child(@command) eq 'affected' ? 1 : 0;
}

1;
