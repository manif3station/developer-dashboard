package Developer::Dashboard::Web::StarmanServer;

use strict;
use warnings;

use parent qw(Starman::Server);

our $VERSION = '6.59';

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

# idle_loop_hook($ready)
# The Net::Server parent hook, called every parent slice
# (Starman's check_for_waiting is one second): the standing
# websocket companion's pump and reap (issue 595), so a
# companion killed mid-serve is named loud in the log and
# reaped by the serve's own tick, never by an HTTP request
# that happened to arrive. Nothing where no companion stands.
# Input: the parent's ready handles, unused.
# Output: nothing.
sub idle_loop_hook {
    Developer::Dashboard::WebSocket::tick_standing()
      if $INC{'Developer/Dashboard/WebSocket.pm'};
    return;
}

# child_init_hook()
# In each worker the master forks: the companion's control pipe
# ends are closed and the copied record dropped before the stock
# child setup (issue 595), so no worker holds a control
# descriptor or keeps end of file from the master.
# Input: none.
# Output: nothing.
sub child_init_hook {
    my ($self) = @_;
    Developer::Dashboard::WebSocket::close_control_in_child()
      if $INC{'Developer/Dashboard/WebSocket.pm'};
    return $self->SUPER::child_init_hook;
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

=head2 idle_loop_hook

The Net::Server parent hook, called every parent slice: ticks the
standing websocket companion's pump and reap (issue 595), so a
companion killed mid-serve is named loud and reaped by the serve's
own tick. Nothing where no companion stands.

=head2 child_init_hook

In each worker the master forks, closes the companion's control pipe
ends and drops the copied record before the stock child setup, so no
worker holds a control descriptor.

=head1 SEE ALSO

L<Developer::Dashboard::Web::StarmanHandler> - the Plack
handler that serves through this class.
L<Developer::Dashboard::RuntimeManager> - registers the
companion teardown as the close hook.

=head1 PURPOSE

This module is the Starman server the dashboard serves through. Beyond the stock server it carries one process-wide close hook, held in a class variable, and runs that hook from inside the server's close, before the workers are closed and the process exits.

=head1 WHY IT EXISTS

It exists because the stock server's close path offers no dashboard-owned step: Net::Server ends the process from within its own signal handler, so anything a caller placed after the serve never runs on a signal-driven ending. The websocket companion's teardown has to run at exactly that point or the processes the companion spawned are orphaned by the serve's exit, so the dashboard needs a server class whose close it can hook - this class is that hook point, and nothing more.

=head1 WHEN TO USE

Use this file when changing what runs as the dashboard's serve closes, when registering or clearing the close hook, or when a serve ending starts stranding processes the web process spawned. Behaviour of the serve while it runs - workers, sockets, request handling - stays with the stock classes and is not changed here.

=head1 HOW TO USE

Do not construct this class directly in product code: name it through C<Developer::Dashboard::Web::StarmanHandler>, which builds it with the stock handler's option preparation. Register the process's teardown once, before the serve starts, with the class method C<set_close_hook>, as C<Developer::Dashboard::RuntimeManager> does when it starts the websocket companion in the web process. The hook then runs inside C<pre_server_close_hook> on every close of the serve, guarded so a hook that fails warns instead of breaking the close. Clear the registration with C<set_close_hook(undef)> in a process that outlives its serve.

=head1 WHAT USES IT

It is used by C<Developer::Dashboard::Web::StarmanHandler>, which constructs it for every non-Windows serve, and by C<Developer::Dashboard::RuntimeManager>, which registers the websocket companion's teardown as its close hook. The stop and restart behaviour that registration produces is judged by the issue 343 pins in C<t/1123-serve-stop-spawned-trees.t>.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::Web::StarmanServer -e 1

Compile and load the module from a source checkout before running anything larger.

Example 2:

  prove -lv t/1123-serve-stop-spawned-trees.t

Run the pins that judge the companion teardown the close hook exists to run at every serve ending.

Example 3:

  prove -lv t/09-runtime-manager.t

Run the runtime manager suite that covers the stop and restart paths which register and rely on the hook.

=cut
