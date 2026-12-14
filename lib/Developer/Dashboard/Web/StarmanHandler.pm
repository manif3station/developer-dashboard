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

=head1 PURPOSE

This module is the Plack handler the dashboard's runner serves through on non-Windows platforms. It behaves as the stock Starman handler in every respect but one: the server it constructs and serves through is C<Developer::Dashboard::Web::StarmanServer>, the dashboard's own server class, instead of the stock C<Starman::Server>.

=head1 WHY IT EXISTS

It exists because Plack::Runner builds the handler by name and the stock handler hard-wires the stock server class, so without a handler of its own the dashboard's server class would never be the one serving and its close hook would never run. This class makes that single substitution - server class only - and deliberately changes nothing else about how a serve is prepared or run.

=head1 WHEN TO USE

Use this file when changing which server class the dashboard serves through, or when the runner's server selection itself changes. Option handling, the Server::Starter support and the net_server_* argument collection are the stock handler's behaviour and are only mirrored here, never extended.

=head1 HOW TO USE

Name the class in the Plack runner as C<+Developer::Dashboard::Web::StarmanHandler> - the leading plus marks a fully qualified class name for Plack's class loading - exactly as the runner builder in C<Developer::Dashboard::Web::Server> does for every non-Windows serve. Its C<run> method then prepares the stock handler's options, including the C<Server::Starter> ISA arrangement and the C<net_server_*> argument collection, and serves the application through C<Developer::Dashboard::Web::StarmanServer>. Do not instantiate it outside a runner.

=head1 WHAT USES IT

It is used by C<Developer::Dashboard::Web::Server>, whose runner builder selects it as the server for every non-Windows serve; Windows serves keep the standalone handler, whose endings the runtime manager reaches by its own path. Every serve the issue 343 pins in C<t/1123-serve-stop-spawned-trees.t> stop and restart is built through this handler.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::Web::StarmanHandler -e 1

Compile and load the module from a source checkout before running anything larger.

Example 2:

  prove -lv t/1123-serve-stop-spawned-trees.t

Run the pins whose serves are built through this handler and whose endings the substituted server class has to close correctly.

Example 3:

  prove -lv t/09-runtime-manager.t

Run the runtime manager suite covering the serve lifecycle this handler participates in.

=cut
