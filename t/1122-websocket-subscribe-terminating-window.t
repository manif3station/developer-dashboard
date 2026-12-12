use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::FileRegistry;

# Issue 342 pins: a subscribe that lands while the identity's
# producer stands in its terminating window must start a fresh
# producer, not join the dying run. The classification (the
# finder tester's, accepted on the ticket): the subscribe
# handler attaches a new client to any record standing under
# the identity with no check on its terminating state, and the
# reaper's terminating branch frees the record on its own
# schedule without detaching or rehoming a client who joined
# during the window - so the late subscriber's subscription
# points at a deleted record and no producer is ever spawned
# for it.
#
# The staging lands the subscribe inside the window on the
# teardown's own bounds, not on a race won by luck: the family
# cannot die before the termination's TERM step runs, and the
# record cannot be freed before the completion step, which
# cannot run until a full second past the termination's
# start, with a further sweep after that. The pins therefore
# poll for the first sight of the family's death and subscribe
# at once - at that moment the teardown has begun and the
# free is structurally at least a second away, on any
# platform.
#
# Pin A enters the window through the unsubscribe path,
# pin B through the abandonment path (the sole listener's
# socket closes with no unsubscribe frame), and pin C is the
# standing guard: a subscribe after the record is freed
# behaves exactly as it does today.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} $content;
    close $fh;
    return 1;
}

# The wstree fixture skill, the t/1064 shape: the command
# forks a child that sleeps forever, then ticks its own and
# the child's pid, so the pins read the family straight off
# the stream.
my $skill_dir = $paths->skill_root('wstree');
make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
_write( File::Spec->catfile( $skill_dir, 'SKILL.md' ), "# wstree\n" );
my $CHILD_AND_TICKS =
    "my \$child = fork();\ndie \"fork failed\" if !defined \$child;\n"
  . "if (\$child == 0) { open STDOUT, '>', '/dev/null' or exit 1; open STDERR, '>', '/dev/null' or exit 1; while (1) { sleep 1; } exit 0; }\n"
  . "my \$n = 0;\nwhile (1) { \$n++; print \"tree tick parent=\$\$ child=\$child n=\$n\\n\"; select undef, undef, undef, 0.4; }\n";
_write( File::Spec->catfile( $skill_dir, 'cli', 'parent' ),
        "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n" . $CHILD_AND_TICKS );
chmod 0755, File::Spec->catfile( $skill_dir, 'cli', 'parent' );

my $COOKIE;
{
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 ) : undef;
my $started = $server && eval { $server->start; 1 };
ok( $started, 'the WebSocket server starts with a 2 second idle window' );

# Every pid this file ever sees is recorded, and the END block
# KILLs any of them still running: a failed run must not leave
# the fixture family behind on the box.
my @known_pids;
END { for my $pid (@known_pids) { eval { kill 'KILL', $pid } } }

sub pid_running {
    my ($pid) = @_;
    return 0 if !$pid || !kill 0, $pid;
    if ( open my $fh, '<', "/proc/$pid/stat" ) {
        my $stat = <$fh>;
        close $fh;
        return 0 if $stat && $stat =~ /\) Z /;
    }
    return 1;
}

sub await_dead {
    my ( $pid, $seconds ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        return 1 if !pid_running($pid);
        Time::HiRes::sleep(0.1);
    }
    return !pid_running($pid);
}

sub conn {
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
    return $sock;
}

# Producer frames travel inside the frame envelope (item 87),
# so the tick matcher reads the envelope's payload, and only
# there.
use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;
sub unwrapped {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( $env && ref $env eq 'HASH' && exists $env->{identity}
          && defined $env->{payload} && !ref $env->{payload} )
      ? $env->{payload}
      : '__NOT_AN_ENVELOPE__';
}

sub await_tick {
    my ( $sock, $seconds ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        next if !defined $opcode || $opcode != 1 || !defined $payload;
        my $text = unwrapped($payload);
        if ( $text =~ /tree tick parent=(\d+) child=(\d+)/ ) {
            push @known_pids, $1, $2;
            return ( $1 + 0, $2 + 0 );
        }
    }
    return ( undef, undef );
}

sub drain {
    my ( $sock, $seconds ) = @_;
    my $deadline = time() + $seconds;
    my $frames = 0;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        next if !defined $opcode || $opcode != 1;
        $frames++ if defined $payload && unwrapped($payload) =~ /tree tick/;
    }
    return $frames;
}

my $ID = 'ws:cmd@wstree.parent';

# Pin A: the unsubscribe entry into the window.
{
    my $a = conn();
    Local::WebSocketProbe::ws_send_text( $a, $ID );
    my ( $p1, $c1 ) = await_tick( $a, 10 );
    ok( $p1 && pid_running($p1), 'pin A premise: the first run commands while subscribed' );
    ok( $c1 && pid_running($c1), 'pin A premise: its child runs while subscribed' );

    Local::WebSocketProbe::ws_send_text( $a, "unsubscribe $ID" );
    ok( await_dead( $p1, 12 ), 'pin A premise: after the last unsubscribe the command pid dies' );
    ok( await_dead( $c1, 12 ), 'pin A premise: the child pid dies with it' );

    # The first sight of the family's death: the TERM step has
    # run and the record's free is structurally a second and a
    # sweep away. The subscribe below lands inside the window
    # on the teardown's own bounds.
    my $b = conn();
    Local::WebSocketProbe::ws_send_text( $b, $ID );
    my ( $p2, $c2 ) = await_tick( $b, 10 );
    ok( $p2 && $p2 != $p1,
        'pin A: the in-window subscribe streams from a fresh producer with a new pid' );
    ok( $c2 && $c2 != $c1 && pid_running($c2),
        'pin A: the fresh producer runs its own child' );
    ok( !pid_running($p1), 'pin A: the dying run command stays dead - its teardown is undisturbed' );
    ok( !pid_running($c1), 'pin A: the dying run child stays dead with it' );
    ok( $p2 && drain( $b, 3 ) >= 1, 'pin A: the fresh producer keeps streaming past its first tick' );

    Local::WebSocketProbe::ws_send_text( $b, "unsubscribe $ID" ) if $p2;
    ok( $p2 && await_dead( $p2, 12 ), 'pin A: the fresh producer dies on its own unsubscribe' );
    ok( $c2 && await_dead( $c2, 12 ), 'pin A: the fresh producer child dies with it' );

    my $c = conn();
    Local::WebSocketProbe::ws_send_text( $c, $ID );
    my ( $p3, undef ) = await_tick( $c, 10 );
    ok( $p3 && $p3 != $p1 && $p3 != $p2,
        'pin A: after the overlap a further subscribe streams with a third pid - the identity is left reusable' );
    Local::WebSocketProbe::ws_send_text( $c, "unsubscribe $ID" ) if $p3;
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
    Local::WebSocketProbe::ws_send_close($b);
    close $b;
    Local::WebSocketProbe::ws_send_close($a);
    close $a;
}

# Pin B: the abandonment entry into the window.
{
    my $d = conn();
    Local::WebSocketProbe::ws_send_text( $d, $ID );
    my ( $p1, $c1 ) = await_tick( $d, 10 );
    ok( $p1 && pid_running($p1), 'pin B premise: the run commands while its sole listener is connected' );
    close $d;    # the drop: no close frame, no unsubscribe
    ok( await_dead( $p1, 15 ), 'pin B premise: after the drop and the window the command pid dies' );
    ok( await_dead( $c1, 15 ), 'pin B premise: the child pid dies with it' );

    my $e = conn();
    Local::WebSocketProbe::ws_send_text( $e, $ID );
    my ( $p2, $c2 ) = await_tick( $e, 10 );
    ok( $p2 && $p2 != $p1,
        'pin B: the in-window subscribe after a drop streams from a fresh producer with a new pid' );
    ok( $c2 && $c2 != $c1 && pid_running($c2),
        'pin B: the fresh producer runs its own child' );
    ok( !pid_running($p1), 'pin B: the dropped run command stays dead - its teardown is undisturbed' );
    ok( !pid_running($c1), 'pin B: the dropped run child stays dead with it' );
    Local::WebSocketProbe::ws_send_text( $e, "unsubscribe $ID" ) if $p2;
    Local::WebSocketProbe::ws_send_close($e);
    close $e;
}

# Pin C: the guard - a subscribe after the record is freed.
{
    my $f = conn();
    Local::WebSocketProbe::ws_send_text( $f, $ID );
    my ( $p1, $c1 ) = await_tick( $f, 10 );
    ok( $p1 && pid_running($p1), 'pin C premise: the run commands while subscribed' );
    Local::WebSocketProbe::ws_send_text( $f, "unsubscribe $ID" );
    ok( await_dead( $p1, 12 ), 'pin C premise: after the unsubscribe the command pid dies' );
    ok( await_dead( $c1, 12 ), 'pin C premise: the child pid dies with it' );
    # Past the completion interval and the sweeps: the record
    # is freed by the time this subscribe lands.
    Time::HiRes::sleep(5);
    my $g = conn();
    Local::WebSocketProbe::ws_send_text( $g, $ID );
    my ( $p2, undef ) = await_tick( $g, 10 );
    ok( $p2 && $p2 != $p1,
        'pin C guard: the post-free subscribe streams from a fresh producer with a new pid, as today' );
    Local::WebSocketProbe::ws_send_text( $g, "unsubscribe $ID" ) if $p2;
    Local::WebSocketProbe::ws_send_close($g);
    close $g;
    Local::WebSocketProbe::ws_send_close($f);
    close $f;
}

done_testing;

__END__

=head1 NAME

t/1122-websocket-subscribe-terminating-window.t - pins for a subscribe landing in a producer terminating window

=head1 PURPOSE

To prove that a subscription arriving while the identity's
previous producer is being torn down starts a fresh producer
under the identity, that the dying run's teardown completes
undisturbed, and that a subscription arriving after the
record is freed behaves exactly as it does today.

=head1 WHY IT EXISTS

Issue 342: the subscribe handler attached a new client to a
producer record standing in its terminating window, and the
record's free then dropped that client silently - no producer
was ever spawned for it, so its stream never started. The
shape stopped the Mac leg's full-suite runs at t/1064's P3
cell and reproduced on Linux.

=head1 WHEN TO USE

Run it when the subscription routing, the idle reaper or the
termination steps change, and in the proof set for issue 342.

=head1 HOW TO USE

Run it with prove like any other test file. Its staging
subscribes at the first sight of the terminated family's
death, which the teardown's own bounds place inside the
window on any platform.

=head1 WHAT USES IT

Nothing calls this file; it is a test. The proof jobs and
local prove runs execute it.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1122-websocket-subscribe-terminating-window.t

=cut
