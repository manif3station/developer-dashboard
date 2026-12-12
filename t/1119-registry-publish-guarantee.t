use strict;
use warnings;
use Test::More;
use Config ();
use FindBin qw($Bin);
use File::Path qw(make_path);
use File::Spec;
use Time::HiRes ();

use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Local::WebSocketProbe ();

# Issue 332 pins: the registry publish guarantee.
#
# producer_count answers from registry snapshots the serving
# routine publishes on a buffered channel: a publish that cannot
# be accepted is dropped, and at the base nothing ever re-sends
# the state, so one dropped publish can lose the latest registry
# state permanently - the count then answers a stale world while
# the producers demonstrably run. The guarantee the fix must
# keep: the latest registry state is never permanently lost to
# a dropped publish. The dropped-publish cell stages a drop
# deterministically - the channel filled with messages the drain
# discards, so the snapshot carrying the second identity cannot
# be accepted - and judges only convergence: any mechanism that
# keeps the guarantee (a reliable publish, a republish, a pull
# on read) passes, and a settle window on the reader alone
# cannot, because the state itself is what was lost. Both cells
# subscribe their identities under distinct ids, so the two runs
# genuinely stand concurrently. The second cell is the plain
# two-identities scenario restated as a guard.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

sub _payloads_of {
    my ( $identity, @frames ) = @_;
    my @out;
    for my $frame (@frames) {
        my $env = eval { $JSON->decode($frame) };
        push @out,
          ( $env && ref $env eq 'HASH' && ( $env->{identity} // '' ) eq $identity
              && defined $env->{payload} && !ref $env->{payload} )
          ? $env->{payload}
          : '__NOT_AN_ENVELOPE__';
    }
    return @out;
}

# Builds and starts one server in its own fixture home, with the
# long-lived lines command and a helper session. Returns the
# server, its port and the session cookie.
sub _make_server {
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, 'lines' );
    open my $fh, '>', $script or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\n";
    print {$fh} "use strict; use warnings;\n";
    print {$fh} "print 'args: ', join( ' ', \@ARGV ), \"\\n\";\n";
    print {$fh} "for my \$i ( 1 .. 300 ) { print \"line \$i\\n\"; select( undef, undef, undef, 0.2 ); }\n";
    close $fh;
    chmod 0755, $script;
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::SessionStore;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $store   = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session = $store->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    my $cookie  = 'dashboard_session=' . $session->{session_id};
    my $server  = $LOADED
      ? Developer::Dashboard::WebSocket->new( paths => $paths )
      : undef;
    my $started = $server && eval { $server->start; 1 };
    return ( $server, $port, $cookie, $started );
}

sub _subscribe {
    my ( $port, $cookie, $subscription ) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $cookie );
    return undef if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, $subscription );
    return $sock;
}

sub _count_reaches {
    my ( $server, $want, $seconds ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while (1) {
        my $count = $server->producer_count;
        return 1 if $count == $want;
        return 0 if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep(0.05);
    }
}

my $THREADS = $Config::Config{useithreads};

# Cell 1: the dropped publish.
{
    my ( $server, $port, $cookie, $started ) = _make_server();
    SKIP: {
        skip 'this perl is built without interpreter threads', 9 if !$THREADS;
        skip 'server did not start', 9 if !$started;
        ok( $started, 'dropped publish: the server starts' );
        my $SUB_A = 'ws:cmd:alpha:wsfixture.lines?alpha';
        my $SUB_B = 'ws:cmd:beta:wsfixture.lines?gamma';
        my $a = _subscribe( $port, $cookie, $SUB_A );
        ok( $a, 'dropped publish: the first identity subscribes' );
        my @a_first = _payloads_of( $SUB_A, Local::WebSocketProbe::ws_collect_text( $a, 1.2 ) );
        ok( ( grep { $_ eq 'args: alpha' } @a_first ),
            'dropped publish: the first producer streams' );
        ok( _count_reaches( $server, 1, 10 ),
            'dropped publish: the count first converges on the one running producer (premise)' );

        # Fill the registry channel with messages the drain
        # discards, so the next snapshot cannot be accepted.
        require Developer::Dashboard::GoRoutine;
        my $chan   = $server->{chan_registry};
        my $filled = 0;
        while (1) {
            my $which = Developer::Dashboard::GoRoutine::choose(
                { send => [ $chan, 'issue-332-fill' ] },
                { default => 1 } );
            last if $which < 0;
            $filled++;
        }
        ok( $filled >= 60,
            'dropped publish: the registry channel is filled, so the next publish cannot be accepted (premise)' );

        my $b = _subscribe( $port, $cookie, $SUB_B );
        ok( $b, 'dropped publish: the second identity subscribes' );
        my @b_first = _payloads_of( $SUB_B, Local::WebSocketProbe::ws_collect_text( $b, 1.2 ) );
        ok( ( grep { $_ eq 'args: gamma' } @b_first ),
            'dropped publish: the second producer demonstrably runs and streams' );
        ok( _count_reaches( $server, 2, 10 ),
            'dropped publish: the count still converges on the true state - the latest state is not permanently lost' );
        Time::HiRes::sleep(2);
        is( $server->producer_count, 2,
            'dropped publish: the converged count holds with no further change' );
        close $a if $a;
        close $b if $b;
    }
    $server->stop if $server && $started;
}

# Cell 2: the scenario guard - two identities, both streaming,
# the global count converges and holds.
{
    my ( $server, $port, $cookie, $started ) = _make_server();
    SKIP: {
        skip 'this perl is built without interpreter threads', 6 if !$THREADS;
        skip 'server did not start', 6 if !$started;
        ok( $started, 'scenario: the server starts' );
        my $SUB_C = 'ws:cmd:one:wsfixture.lines?one';
        my $SUB_D = 'ws:cmd:two:wsfixture.lines?two';
        my $c = _subscribe( $port, $cookie, $SUB_C );
        my $d = _subscribe( $port, $cookie, $SUB_D );
        ok( $c && $d, 'scenario: both identities subscribe' );
        my @c_first = _payloads_of( $SUB_C, Local::WebSocketProbe::ws_collect_text( $c, 1.2 ) );
        my @d_first = _payloads_of( $SUB_D, Local::WebSocketProbe::ws_collect_text( $d, 1.2 ) );
        ok( ( grep { $_ eq 'args: one' } @c_first ) && ( grep { $_ eq 'args: two' } @d_first ),
            'scenario: both producers stream' );
        ok( _count_reaches( $server, 2, 10 ),
            'scenario: the global count converges on two producers' );
        Time::HiRes::sleep(2);
        is( $server->producer_count, 2, 'scenario: the count holds at two' );
        close $c if $c;
        close $d if $d;
    }
    $server->stop if $server && $started;
}

done_testing;

__END__

=head1 NAME

t/1119-registry-publish-guarantee.t - pins for the registry publish guarantee (issue 332)

=head1 PURPOSE

Pins the guarantee that the latest WebSocket producer registry state is never permanently lost to a dropped publish: after a snapshot is dropped, the producer count still converges on the true state and holds it.

=head1 WHY IT EXISTS

Issue 332: the serving routine publishes registry snapshots on a buffered channel with a try-send, so a snapshot that cannot be accepted is dropped and never re-sent, and the global producer count has no settle window. A single dropped publish can therefore leave the count answering a stale state indefinitely while the producers demonstrably run.

=head1 WHEN TO USE

Run when changing how the serving routine publishes registry state, how producer_count reads it, or the registry channel's shape.

=head1 HOW TO USE

Run with prove against the distribution's lib and blib paths like the other WebSocket suites. The dropped-publish cell fills the registry channel with drain-discarded messages to stage the drop deterministically; the scenario cell restates the two-identities case as a guard.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. It drives the product through Local::WebSocketProbe and reads the server's registry channel name to stage the drop.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1119-registry-publish-guarantee.t

=cut
