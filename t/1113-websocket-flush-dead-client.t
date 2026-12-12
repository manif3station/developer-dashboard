use strict;
use warnings;

# NAME: websocket-flush-dead-client - a survival GUARD for the
# serving loop's read-first order (issue 320's second file;
# the defect pin itself is t/1114, on the fixture surface).
#
# WHAT THIS FILE IS: not the defect pin it was drafted as.
# The 320 investigation first attributed the t/1061 SIGPIPE
# deaths (CPAN Testers report d8c333aa on 6.57: Wstat 13,
# Tests 20, Failed 0) to the serving loop's _flush_client,
# whose bare syswrite treats an undefined return as the
# dead-socket case - a branch a default-disposition SIGPIPE
# would pre-empt, unlike the stdin-pipe path, where
# GoRoutineProcess.xs blocks the signal by design ("a dead
# reader must come back as EPIPE, never as a signal that
# kills the calling process"). A bare engine-thread syswrite
# to a reset socket does die at exit 141; the capability is
# real. But the pin evidence settled the field death on the
# fixture's own writes (t/1114), and this file's strongest
# forcing ran 13 of 13 clean on the unfixed product.
#
# WHY IT IS GREEN, stated plainly: the serving loop
# processes ready readers before any flush step in every
# slice, so a departed client is reaped by the read path
# before the flush can write to its socket. The flush's
# safety rests on that order. This guard pins the outcome -
# survival, and the drop read off the status surface - so
# the file goes red the day the slice order changes and the
# latent exposure becomes real. Ryan's ruling on the
# evidence, 12 Dec 2026: it lands as a guard, not as the
# defect pin.
#
# THE PIN: through the real serving path, in-process. A
# healthy client H subscribes to the once-a-second collector
# stream and to the status identity, whose snapshots carry
# total_receivers - the drop is read off the product's own
# surface. A doomed client D subscribes to the same stream
# with its receive buffer shrunk to the minimum, and never
# reads: within some twenty ticks its window is shut, the
# server's out-buffer for D is stuck non-empty (the flush's
# would-block path keeps it, slice after slice, far under
# the 1 MiB overflow latch), and _flush_pending keeps
# retrying that buffer. D then closes hard (SO_LINGER 0,
# with unread data pending: a reset, not a polite close).
# The test issues no further writes on D's socket - a write
# counter on D's sends proves it - while the flush's retries,
# harmless EAGAIN while D lived, meet a dead socket instead.
# Assertions: the process survives and keeps streaming to H;
# a status snapshot shows total_receivers fallen back (D
# dropped by the existing branch); a fresh client is served
# after the drop; and the fixture-write counter never moved
# after the close, so a death here could only be the
# product's write. (What the forcing in fact proved: even
# with the buffer stuck and retries every slice, the read
# path reaps the reset client before any flush writes -
# the reap, not an absence of attempts, is what this guard
# now holds.)
#
# EXPECTED STATE: green on the product as it stands, and
# green by the mechanism named above, not by luck - the
# forcing below (a stuck out-buffer plus a reset close) is
# the strongest the pin programme found, and it ran 13 of
# 13 clean. Treat a red here as a slice-order change until
# proven otherwise.
#
# HOW TO USE: prove -Ilib t/1113-websocket-flush-dead-client.t
#
# WHAT USES IT: The issue 320 TDD branch
# (test/issue320-flush-sigpipe-pins).

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET ();
use Socket qw(SOL_SOCKET SO_LINGER SO_RCVBUF);
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Time::HiRes ();
use JSON::PP ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::WebSocket;

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh;
    return;
}

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
my $job = {
    name     => 'indrun',
    command  => q{perl -e "print qq(indrun tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($job);
my $loop_pid;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    $loop_pid = $runner->start_loop($job);
}
ok( $loop_pid, 'the fixture collector loop starts' );
Time::HiRes::sleep(2.4);

my $COOKIE;
{
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

my $server = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 30 );
my $started = eval { $server->start; 1 };
ok( $started, 'the WebSocket server starts' );

my $JSON = JSON::PP->new->allow_nonref;
sub unwrapped {
    my ($frame) = @_;
    my $env = eval { $JSON->decode( $frame // '' ) };
    return ( $env && ref $env eq 'HASH' && exists $env->{identity}
          && defined $env->{payload} && !ref $env->{payload} )
      ? $env->{payload}
      : $frame;
}

# Read frames from a socket until $done->() is true or the
# deadline passes; returns everything the matchers collected.
sub collect_until {
    my ( $sock, $seconds, $done, $collect ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        next if !defined $opcode || $opcode != 1;
        $collect->( $payload, unwrapped($payload) );
        return 1 if $done->();
    }
    return $done->();
}

sub is_tick {
    my ($payload) = @_;
    return $payload =~ /indrun tick/ ? 1 : 0;
}

sub snapshot_receivers {
    my ($raw) = @_;
    my $value = eval { $JSON->decode( $raw // '' ) };
    return undef if !$value || ref $value ne 'HASH';
    my $summary = ( $value->{payload} && ref $value->{payload} eq 'HASH' )
      ? $value->{payload}
      : $value;
    return $summary->{total_receivers};
}

my $STREAM = 'ws:collector:indrun';
my $STATUS = 'ws:cmd@d2.ws.status';

# --- H: the healthy witness, on the stream and the status
# --- identity, so the drop is read off the status surface.
my ( $h, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
Local::WebSocketProbe::ws_send_text( $h, $STREAM );
Local::WebSocketProbe::ws_send_text( $h, $STATUS );
my $receivers;
collect_until( $h, 15, sub { defined $receivers && $receivers == 2 },
    sub { my $r = snapshot_receivers( $_[0] ); $receivers = $r if defined $r; } );

is( $receivers, 2, 'status surface live: H counts as two receivers (stream and status)' );

# --- D: the doomed client. Every fixture write to D goes
# --- through d_send, counted; after the hard close the count
# --- must never move again.
my ( $d, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
$d->setsockopt( SOL_SOCKET, SO_RCVBUF, 1024 );
my $d_writes = 0;
my $d_send = sub {
    $d_writes++;
    Local::WebSocketProbe::ws_send_text( $d, $_[0] );
};
$d_send->($STREAM);
$receivers = undef;
collect_until( $h, 15, sub { defined $receivers && $receivers == 3 },
    sub { my $r = snapshot_receivers( $_[0] ); $receivers = $r if defined $r; } );
is( $receivers, 3, 'D counts as a live receiver before the close' );

# D never reads. Ticks back up behind its shrunken window
# until the server's out-buffer for D is stuck non-empty;
# H is drained meanwhile so the witness stays current, and
# the receiver count is watched to prove D stayed counted
# (not latched out, not reaped) for the whole build-up.
my $buildup_receivers;
collect_until( $h, 30, sub { 0 },
    sub { my $r = snapshot_receivers( $_[0] ); $buildup_receivers = $r if defined $r; } );
is( $buildup_receivers, 3, 'D stayed a counted receiver through the build-up' );

# --- The hard close: a reset, not a close frame. From here
# --- the test issues no write on D's socket at all.
$d->setsockopt( SOL_SOCKET, SO_LINGER, pack( 'ii', 1, 0 ) );
close $d;
my $d_writes_at_close = $d_writes;

# --- The exposure window: ticks keep queueing for D and the
# --- flush keeps meeting the dead socket. On the unfixed
# --- product the process dies here. H's frames are the
# --- witness: ticks after the close prove serving survived;
# --- a snapshot back at two receivers proves the drop.
my $ticks_after = 0;
$receivers = undef;
collect_until( $h, 30,
    sub { $ticks_after >= 2 && defined $receivers && $receivers == 2 },
    sub {
        $ticks_after++ if is_tick( $_[1] );
        my $r = snapshot_receivers( $_[0] );
        $receivers = $r if defined $r;
    } );
ok( $ticks_after >= 2, 'the process survived the flush to the dead client and kept streaming to H' );
is( $receivers, 2, 'the dead client was dropped: total_receivers fell back to two' );

# --- A fresh client is served after the drop.
my ( $n, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
Local::WebSocketProbe::ws_send_text( $n, $STREAM );
my $n_tick = 0;
collect_until( $n, 10, sub { $n_tick }, sub { $n_tick = 1 if is_tick( $_[1] ); } );
ok( $n_tick, 'a fresh client subscribes and receives the stream after the drop' );

is( $d_writes, $d_writes_at_close,
    'instrumentation: no fixture write touched the dead socket after its close' );

$server->stop if $started;
$runner->stop_loop('indrun') if $loop_pid;
done_testing();

__END__

=head1 NAME

websocket-flush-dead-client - survival guard for the serving loop's read-first slice order

=head1 PURPOSE

Hold the serving loop to the outcome its slice order currently
guarantees: when a subscribed client vanishes mid-stream, the
process survives, the departed client is dropped, and the
remaining clients are served without interruption. The guard
drives a real in-process server with a healthy witness client
and a doomed client whose receive window is shut so the
server's out-buffer for it sticks, then kills the doomed
client with a reset close and reads the result off the
status surface.

=head1 WHY IT EXISTS

Issue 320's investigation first blamed the serving loop's
client flush for the SIGPIPE death in CPAN Testers report
d8c333aa: _flush_client syswrites to a client socket with no
signal protection, where the stdin-pipe write in
GoRoutineProcess.xs blocks SIGPIPE by design. The pin
evidence acquitted the flush in practice - every slice
handles ready readers before any flush step, so a dead
client is reaped before the flush can write to it - and
convicted the test fixture's own writes instead (t/1114).
The flush's safety therefore rests entirely on that slice
order. This file exists so the order cannot change silently:
the day reads stop preceding flushes, this guard is the
file that goes red.

=head1 WHEN TO USE

Run when the serving loop's slice order, the client read
path, the flush path or the status producer changes, and in
any investigation of a websocket test dying by signal.

=head1 HOW TO USE

prove -Ilib t/1113-websocket-flush-dead-client.t

=head1 WHAT USES IT

The issue 320 branch (test/issue320-flush-sigpipe-pins) and
the AMD64 proof over it, as the guard half of the pair;
t/1114 is the defect half.

=head1 EXAMPLES

The doomed client subscribes to the once-a-second collector
stream with a minimum receive buffer and never reads; some
twenty ticks later its server-side out-buffer is stuck
non-empty. It closes with SO_LINGER 0. The witness keeps
receiving ticks throughout, and a status snapshot shows
total_receivers fallen from three back to two.

=head1 EXPECTED STATE

Green on the product as it stands, by the read-first
mechanism named above rather than by luck: the forcing ran
13 of 13 clean against the unfixed product during the 320
pin programme. A red here means the slice order changed
until proven otherwise.

=cut
