package Developer::Dashboard::Web::StarmanServer;

use strict;
use warnings;

use parent qw(Starman::Server);

our $VERSION = '6.58';

my $CLOSE_HOOK;

# set_close_hook($hook)
# Registers the process's web close hook: the code reference
# the server runs from its close path, before the close
# proceeds. One hook stands per process - a web process
# serves one web service - and registering replaces any
# previous hook. The runtime manager registers its companion
# teardown here when it starts the websocket companion in
# this process (issue 343, arm one), so the serve's own
# signal-driven close runs that teardown before the process
# finishes exiting.
# Input: code reference, or undef to clear the hook.
# Output: true value.
sub set_close_hook {
    my ( $class, $hook ) = @_;
    $CLOSE_HOOK = $hook;
    return 1;
}

# pre_server_close_hook()
# The Net::Server close hook, called from inside
# server_close before the workers are closed, the sockets
# are shut down and the process exits - including when
# server_close runs from the server's own signal handler,
# the path a direct TERM or INT to the serve takes. Runs
# the registered close hook, if any. A hook that fails is
# reported as a warning and never breaks the close itself:
# the serve is ending either way, and a broken close would
# strand the very processes the hook exists to terminate.
# Input: none.
# Output: nothing.
sub pre_server_close_hook {
    my ($self) = @_;
    my $hook = $CLOSE_HOOK or return;
    my $ran = eval { $hook->(); 1 };
    if ( !$ran ) {
        my $error = $@ || 'unknown error';
        chomp $error;
        warn "Dashboard web close hook did not run cleanly: $error\n";
    }
    return;
}

1;

__END__

=head1 NAME

Developer::Dashboard::Web::StarmanServer - the dashboard's Starman server, with a close hook

=head1 SYNOPSIS

    # In the Plack handler the dashboard serves through:
    my $server = Developer::Dashboard::Web::StarmanServer->new;
    $server->run($app, \%options);

    # In the process that owns what must end with the serve:
    Developer::Dashboard::Web::StarmanServer->set_close_hook(
        sub { ... teardown ... } );

=head1 DESCRIPTION

A Starman::Server that runs one registered hook from inside
its close path. Net::Server's server_close exits the process
from within its own signal handler, so code placed after the
serve in the caller never runs on a signal-driven ending;
the close hook is the point that does run, before the
workers are closed and the process exits. The dashboard
uses it for the websocket companion's teardown (issue 343):
the runtime manager registers that teardown when it starts
the companion in the web process, and every close of the
serve - a control-side stop's TERM, a direct signal to a
foreground serve, a restart's stop phase - runs the
teardown before the process finishes exiting, so the
processes the companion spawned terminate with the serve
instead of being orphaned by its exit.

=head1 METHODS

=head2 set_close_hook($hook)

Class method. Registers the process's close hook, replacing
any previous one; pass undef to clear it. One hook stands
per process, matching the one web service a web process
serves.

=head2 pre_server_close_hook()

The Net::Server hook, inherited in name from Net::Server
and overridden here: runs the registered close hook, if
any, warning rather than failing if the hook itself fails.

=head1 SEE ALSO

L<Developer::Dashboard::Web::StarmanHandler> - the Plack
handler that serves through this class.
L<Developer::Dashboard::RuntimeManager> - registers the
companion teardown as the close hook.

=cut
