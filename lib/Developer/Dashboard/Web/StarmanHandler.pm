package Developer::Dashboard::Web::StarmanHandler;

use strict;
use warnings;

use parent qw(Plack::Handler::Starman);

use Developer::Dashboard::Web::StarmanServer ();

our $VERSION = '6.58';

# run($app)
# Serves the application through the dashboard's Starman
# server class instead of the stock one, so the serve's
# close path carries the dashboard's close hook (see
# Developer::Dashboard::Web::StarmanServer). Otherwise the
# stock handler's run, unchanged: the Server::Starter ISA
# swap applies to Starman::Server exactly as there, and the
# net_server_* options are collected the same way.
# Input: PSGI application code reference.
# Output: nothing; serves until the server closes.
sub run {
    my ( $self, $app ) = @_;

    if ( $ENV{SERVER_STARTER_PORT} ) {
        require Net::Server::SS::PreFork;
        @Starman::Server::ISA = qw(Net::Server::SS::PreFork);    ## no critic (Variables::ProhibitPackageVars)
    }

    my %nsa;
    while ( my ( $key, $value ) = each %$self ) {
        $key =~ s/^net_server_// or next;
        $nsa{$key} = $value;
    }
    $self->{net_server_args} = \%nsa if %nsa;

    Developer::Dashboard::Web::StarmanServer->new->run( $app, { %$self } );
    return;
}

1;

__END__

=head1 NAME

Developer::Dashboard::Web::StarmanHandler - the dashboard's Plack handler for Starman

=head1 SYNOPSIS

    # In the Plack runner the dashboard builds:
    $runner->parse_options(
        '--server', '+Developer::Dashboard::Web::StarmanHandler',
        ...
    );

=head1 DESCRIPTION

A Plack::Handler::Starman that serves through
L<Developer::Dashboard::Web::StarmanServer> instead of the
stock Starman::Server, so the serve's close path runs the
dashboard's registered close hook (the websocket
companion's teardown, issue 343) before the process exits.
Everything else - the option handling, the Server::Starter
ISA swap, the net_server_* argument collection - is the
stock handler's behaviour, unchanged.

=head1 METHODS

=head2 run($app)

Serves the PSGI application through
L<Developer::Dashboard::Web::StarmanServer>, with the
stock handler's option preparation.

=head1 SEE ALSO

L<Developer::Dashboard::Web::StarmanServer> - the server
class this handler serves through, and the close hook it
carries.

=cut
