use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;
use Test::More;

# Item 71, the product half: a d2 auth command must not carry the
# web stack. The staged auth helper execs _dashboard-core, whose
# require block loads Web::App and Web::Server alongside Auth;
# Web::Server loads IO::Socket::SSL at compile time, and with it
# Net::SSLeay - the dependency set's only libcrypto linker. On a
# machine where a second libcrypto is present, that unneeded load
# is the clash surface: the auth files abort, and d2 auth add-user
# dies at exit 134 with the user uncreated. These pins drive the
# real command path with a %INC witness (Local::IncSuspectDump,
# loaded into every perl of the chain through PERL5OPT) and assert
# both halves of the behaviour: the command works, and no process
# in its chain loaded the SSL or web stack to do it.

my $repo      = File::Spec->catdir( $FindBin::Bin, '..' );
my $perl      = $^X;
my $lib       = File::Spec->catdir( $repo, 'lib' );
my $tlib      = File::Spec->catdir( $FindBin::Bin, 'lib' );
my $dashboard = File::Spec->catfile( $repo, 'bin', 'd2' );
my $home      = tempdir( CLEANUP => 1 );
my $dump      = File::Spec->catfile( $home, 'inc-dump.txt' );

sub _run_auth {
    my (@args) = @_;
    my $cmd = join ' ', $perl, "-I'$lib'", "'$dashboard'", @args;
    my ( $stdout, $stderr, $status ) = capture { system $cmd };
    return ( $stdout . $stderr, $status >> 8, $status & 127 );
}

my ( $add_out, $add_exit, $add_signal );
my ( $list_out, $list_exit, $list_signal );
{
    local $ENV{HOME}       = $home;
    local $ENV{PERL5LIB}   = join( ':', $tlib, defined $ENV{PERL5LIB} ? $ENV{PERL5LIB} : () );
    local $ENV{PERL5OPT}   = '-MLocal::IncSuspectDump';
    local $ENV{DD_INC_DUMP} = $dump;
    ( $add_out, $add_exit, $add_signal ) = _run_auth( 'auth', 'add-user', 'loadpath', 'load-pass-123' );
    ( $list_out, $list_exit, $list_signal ) = _run_auth( 'auth', 'list-users' );
}

is( $add_exit, 0, 'd2 auth add-user exits 0' );
is( $add_signal, 0, 'd2 auth add-user is not killed by a signal' );
like( $add_out, qr/"username"\s*:\s*"loadpath"/, 'add-user reports the created user' );
is( $list_exit, 0, 'd2 auth list-users exits 0' );
like( $list_out, qr/"username"\s*:\s*"loadpath"/, 'list-users shows the created user' );

my @suspects;
if ( open my $fh, '<', $dump ) {
    @suspects = <$fh>;
    close $fh;
}
chomp @suspects;
is( scalar @suspects, 0,
    'no process in the auth command chain loaded the SSL or web stack' )
  or diag("loaded unnecessarily: @suspects");

done_testing;

__END__

=pod

=head1 NAME

1037-auth-load-path.t - pin that the d2 auth command path loads no SSL or web stack

=head1 PURPOSE

Drive the real d2 auth add-user and list-users commands with a
%INC witness loaded into every perl process of the chain, and
assert the command completes while no process in the chain loaded
IO::Socket::SSL, Net::SSLeay, Dancer2 or the product web stack -
the unneeded libcrypto surface behind the item 71 aborts.

=head1 WHY THIS TEST EXISTS

Item 71: on a machine with two libcrypto implementations present,
processes carrying both abort with signal 6. The Auth stack needs
no SSL and no web stack, yet the staged core loader required both
into every auth command process. The remedy is a load-path
behaviour - the auth command working without those loads - and
this file is its pin: the completion assertions guard the
function, the witness assertion guards the load.

=head1 OWNER

Developer Dashboard test suite (t/).

=head1 SEE ALSO

t/1038-libcrypto-clash-probe.t for the detection half of the
item 71 remedy; t/1025-auth-legacy-rehash.t and t/57-hunt-auth.t
for the gated Auth files; t/05-cli-smoke.t for the wider CLI
surface.

=cut
