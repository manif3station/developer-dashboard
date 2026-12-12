use strict;
use warnings;

# NAME: websocket-probe-send-after-drop - issue 320 pins,
# re-scoped by Ryan's ruling on the pin evidence: a fixture
# client whose connection the server has dropped keeps
# sending, and the sends come back as failures the test can
# assert on - never as a SIGPIPE that kills the test process.
#
# PURPOSE: Pin Local::WebSocketProbe's send paths so a dead
# peer comes back as a returned failure, exactly as the
# product's stdin-pipe write takes EPIPE as an error under
# its XS signal block. The fixture now ignores SIGPIPE for
# the whole test process (set at fixture load). The scoped
# form its sibling BrowserProbe uses - a local IGNORE around
# the write - was tried first and failed on evidence: in a
# process whose server runs on an engine thread, the local
# neither suppressed the signal's generation on an EPIPE
# write (an strace of the pin caught the delivery inside the
# local's scope) nor prevented a deferred default-action
# delivery that killed the process at teardown, after a
# fully green plan. The global disposition is what holds.
# Every WebSocketProbe send - ws_send_text, ws_send_frame
# through ws_write_all, ws_send_close - reports the failure
# through its return value for the test to assert on.
#
# WHY IT EXISTS: CPAN Testers report d8c333aa on 6.57 (Chad
# Granum, i686, perl 5.40.5): t/1061 recorded Wstat 13
# (Signal: PIPE), Tests 20, Failed 0 - every subtest passed,
# then the process died by SIGPIPE. The investigation first
# attributed the death to the server's client flush; the pin
# evidence settled it the other way. The serving loop
# processes ready readers before any flush in every slice,
# so a dead client is reaped before the flush can write to
# it (the survival guard for that order is t/1113). The
# fixture has no such shelter: a test that keeps sending on
# a connection the server has legitimately dropped - the
# overflow latch closing a flooded client is the by-design
# case - writes from the main interpreter with SIGPIPE at
# its default disposition, and the first post-reset print
# kills the whole test process. A probe in t/1061's own
# shape died at exit 141 within the first sends after a
# latch drop. Faye's t/1061 instance at a8516cb58 (SIGPIPE
# at test 20, zero failed) is the same file and fixture.
#
# THE PIN: a doomed client D subscribes to a throttled
# flooding command with its receive buffer shrunk to the
# minimum and never reads; the server's out-buffer for D
# passes the 1 MiB latch and the server drops D, observed on
# the status surface (total_receivers falls back) through a
# witness client H. D then sends twenty times in rapid
# succession, plus a frame send and a close send. On the
# unfixed probe the process dies by SIGPIPE inside those
# sends - the red, in the field's own shape. On the fixed
# probe every send returns failure, the witness still
# receives the status stream, and the file completes its
# plan. A control send before the drop returns success, so
# the failure returns are meaningful in both directions.
#
# HOW TO USE: prove -Ilib t/1114-websocket-probe-send-after-drop.t
#
# WHAT USES IT: The issue 320 TDD branch
# (test/issue320-flush-sigpipe-pins).

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET ();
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

my $skill_dir = $paths->skill_root('wsfixture');
make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
_write( File::Spec->catfile( $skill_dir, 'SKILL.md' ), "# wsf\n" );
_write( File::Spec->catfile( $skill_dir, 'cli', 'flood' ),
    "#!/usr/bin/env perl\nuse Time::HiRes ();\nmy \$chunk = ('flood line ' . ('x' x 1000) . \"\\n\") x 64;\nwhile (1) { print \$chunk; Time::HiRes::sleep(0.25); }\n" );
chmod 0755, File::Spec->catfile( $skill_dir, 'cli', 'flood' );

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
sub snapshot_receivers {
    my ($raw) = @_;
    my $value = eval { $JSON->decode( $raw // '' ) };
    return undef if !$value || ref $value ne 'HASH';
    my $summary = ( $value->{payload} && ref $value->{payload} eq 'HASH' )
      ? $value->{payload}
      : $value;
    return $summary->{total_receivers};
}

sub wait_receivers {
    my ( $sock, $want, $seconds ) = @_;
    my $seen;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        next if !defined $opcode || $opcode != 1;
        my $r = snapshot_receivers($payload);
        $seen = $r if defined $r;
        return $seen if defined $seen && $seen == $want;
    }
    return $seen;
}

# --- H: the witness, on the status identity only.
my ( $h, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
Local::WebSocketProbe::ws_send_text( $h, 'ws:cmd@d2.ws.status' );
is( wait_receivers( $h, 1, 15 ), 1, 'status surface live: the witness counts as one receiver' );

# --- D: subscribes to the flood and never reads. Control
# --- first: a send on the live connection returns success.
my ( $d, undef ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $COOKIE );
require Socket;
$d->setsockopt( Socket::SOL_SOCKET(), Socket::SO_RCVBUF(), 1024 );
Local::WebSocketProbe::ws_send_text( $d, 'ws:cmd@wsfixture.flood' );
is( wait_receivers( $h, 2, 15 ), 2, 'D counts as a live receiver' );
my $control = Local::WebSocketProbe::ws_send_text( $d, 'send ws:cmd@wsfixture.flood before the drop' );
ok( $control, 'control: a send on the live connection returns success' );

# --- The drop: D's unread flood passes the out-buffer
# --- latch and the server drops D, by design.
is( wait_receivers( $h, 1, 60 ), 1, 'the server dropped the flooded client (receivers fell back to one)' );
Time::HiRes::sleep(1);

# --- The pinned sends: twenty text sends in rapid
# --- succession, a frame send, and a close send, all on the
# --- dropped connection. On the unfixed probe the process
# --- dies here by SIGPIPE; on the fixed probe every send
# --- returns failure and the file lives to say so.
my $failures = 0;
for ( 1 .. 20 ) {
    my $ok = Local::WebSocketProbe::ws_send_text( $d, "send ws:cmd\@wsfixture.flood after the drop $_" );
    $failures++ if !$ok;
    last if $failures;
}
ok( $failures >= 1, 'a text send after the drop returned failure, and the process survived to see it' );
my @after_results;
push @after_results, Local::WebSocketProbe::ws_send_text( $d, "send ws:cmd\@wsfixture.flood after the failure $_" )
  for 1 .. 5;
ok( ( grep { !$_ } @after_results ) == 5, 'once the dead connection showed itself, every later send returned failure' );
my $frame_result = Local::WebSocketProbe::ws_send_frame( $d, payload => 'after the drop' );
ok( !$frame_result, 'a frame send after the drop returned failure' );
my $close_result = Local::WebSocketProbe::ws_send_close($d);
ok( !$close_result, 'a close send after the drop returned failure' );

# --- The witness is still served: the server lived too.
my $still = wait_receivers( $h, 1, 25 );
ok( defined $still, 'the witness still receives the status stream after the pinned sends' );

close $d;
close $h;
$server->stop if $started;
done_testing();

__END__

=head1 NAME

websocket-probe-send-after-drop - issue 320 defect pin: fixture sends to a dropped connection return failure instead of killing the test process

=head1 PURPOSE

Pin Local::WebSocketProbe's contract for the moment a test
keeps sending on a connection the server has dropped: every
send - text, frame and close - returns failure through its
return value, and the test process lives to assert on it.
The pin manufactures the drop the honest way, through the
server's own overflow latch, and observes it on the status
surface before sending, so the sends are provably aimed at
a connection the server has already closed.

=head1 WHY IT EXISTS

CPAN Testers report d8c333aa on 6.57 recorded t/1061 dead
at Wstat 13 (Signal: PIPE) with all 20 subtests passed and
none failed. The 320 investigation traced the death to the
fixture itself: WebSocketProbe wrote to server-dropped
connections with bare prints, SIGPIPE at its default
disposition, and nothing in the main interpreter reaps a
dead socket before the next print. The sibling fixture
BrowserProbe had met this years earlier with an ignore;
WebSocketProbe never took it. Worse, the scoped form of
that ignore does not survive a threaded test process - the
signal still generated inside the local's scope and a
deferred delivery killed the pin at teardown - so the
fixture now ignores SIGPIPE process-wide from load, and
this file is the evidence that had to exist before that
change could be trusted.

=head1 WHEN TO USE

Run when WebSocketProbe's send functions or its SIGPIPE
disposition change, when the overflow latch or the drop
path changes, and in any investigation of a websocket test
dying by signal.

=head1 HOW TO USE

prove -Ilib t/1114-websocket-probe-send-after-drop.t

=head1 WHAT USES IT

The issue 320 branch (test/issue320-flush-sigpipe-pins) and
the AMD64 proof over it, as the defect half of the pair;
t/1113 is the guard half. Faye's double-check re-proved
this pin in both directions: dead in the field's own shape
against the pristine probe, whole against the fixed one.

=head1 EXAMPLES

A client subscribes to a throttled flooding command with
its receive buffer at the minimum and never reads; the
server's out-buffer for it crosses the 1 MiB latch and the
server drops it, watched by a witness on the status
identity as total_receivers falls from two back to one.
Twenty rapid text sends follow, then a frame send and a
close send: each returns failure, none raises, and the
witness is still receiving snapshots at the end.

=head1 EXPECTED STATE

Red against the pristine probe 8 of 8 runs - five SIGPIPE
deaths at exit 141 and three assertion reds where the old
unconditional return reported success for a dead
connection. Green against the fixed probe, exit 0, with a
control send on the live connection returning success so
the failure returns are meaningful in both directions.

=cut
