use strict;
use warnings;
$SIG{PIPE} = 'IGNORE';
use Test::More;
use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Select ();
use IO::Socket::INET ();
use JSON::PP ();
use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Time::HiRes qw(sleep time);
use Local::WebSocketProbe ();
require Developer::Dashboard::Collector;
require Developer::Dashboard::CollectorRunner;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::IndicatorStore;
require Developer::Dashboard::RuntimeManager;

# Issue 595, Michael's ruling of 19 Dec 2026 21:44 GMT, option 2:
# a companion that fails to start, where the failure is NOT a held
# realtime port, does not take the dashboard down. The web serves
# and stays usable, realtime is named down loudly in the log and
# in status, and it is recovered only by stop/start - never by a
# silent retry loop once the cause goes away. The held-port road
# stays a loud staging failure with the holder untouched; that is
# pinned in t/1231 and the 384 staging pins and is not repeated
# here, except that this file stages a free realtime port, so the
# failure judged cannot be a held port wearing another name.
#
# The failure is staged with the standing ws-setup-fail seam in
# the sessions root (ruling 6 keeps the file seams), through the
# real background start, so the web child, its log and its HTTP
# status are the product's own. Status is /system/status, the
# operator-facing status the usable dashboard itself answers; no
# field spelling is invented - any field whose name says realtime,
# companion or websocket and whose value says down, failed or
# unavailable (or an up/running field plainly false) passes, a
# bare port number or silence does not. The log must name realtime
# down in words: today's "companion did not start" warning over a
# serving web is exactly the quiet shape the ruling replaces, and
# a status with no realtime word at all reds beside it.
#
# No thread guard, by design as in t/1231-t/1235: threadless is
# deciding and a skip is never a pass. Every wait bounded.

plan tests => 15;
my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => Developer::Dashboard::Collector->new( paths => $paths ),
    files => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths => $paths );
my @RUNTIMES;
END { eval { $_->stop_web } for @RUNTIMES; }

sub _manager {
    my $r = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "background path never builds in parent\n" },
        config => $config, files => $files, paths => $paths, runner => $runner );
    push @RUNTIMES, $r;
    return $r;
}
sub _start {
    my ( $http, $ws ) = @_;
    Local::WebSocketProbe::set_web_config( $config,
        { host => '127.0.0.1', port => $http, websocket_port => $ws } );
    my $r = _manager();
    my $pid = eval { $r->start_web( host => '127.0.0.1', port => $http, workers => 1 ) };
    return ( $r, $pid, $@ );
}
sub _http {
    my ( $port, $path ) = @_;
    my $sock = IO::Socket::INET->new( PeerAddr => '127.0.0.1', PeerPort => $port,
        Proto => 'tcp', Timeout => 3 ) or return ( 0, '' );
    print {$sock} "GET $path HTTP/1.0\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n";
    my $raw = '';
    my $sel = IO::Select->new($sock);
    my $until = time() + 10;
    while ( time() < $until && $sel->can_read(1) ) {
        my $chunk = ''; my $n = sysread( $sock, $chunk, 8192 );
        last if !$n; $raw .= $chunk;
    }
    close $sock;
    my ($code) = $raw =~ m{\AHTTP/[\d.]+ (\d+)};
    my ( undef, $body ) = split /\r\n\r\n/, $raw, 2;
    if ( $raw =~ /Transfer-Encoding:\s*chunked/i && defined $body ) {
        my $out = '';
        while ( $body =~ /\A([0-9a-fA-F]+)\r\n/ ) {
            my $len = hex $1; last if !$len;
            $body = substr( $body, length($1) + 2 );
            $out .= substr( $body, 0, $len ); $body = substr( $body, $len + 2 );
        }
        $body = $out;
    }
    return ( $code || 0, $body // '' );
}
sub _accepting {
    my $s = IO::Socket::INET->new( PeerAddr => '127.0.0.1', PeerPort => $_[0],
        Proto => 'tcp', Timeout => 2 );
    return 0 if !$s; close $s; return 1;
}
# Any honest realtime-down field, nested or flat; never a port.
sub _status_down {
    my ($node) = @_;
    if ( ref $node eq 'HASH' ) {
        for my $k ( keys %$node ) {
            my $v = $node->{$k};
            if ( $k =~ /realtime|companion|websocket/i && $k !~ /port/i ) {
                return 1 if !ref $v && defined $v
                  && $v =~ /\b(?:down|failed|failure|unavailable|off|stopped|not[_ ]running)\b/i;
                return 1 if $k =~ /(?:up|running|available|ok|healthy)\z/i
                  && ( ( ref $v eq 'JSON::PP::Boolean' && !$v )
                    || ( !ref $v && defined $v && $v =~ /\A(?:0|false|no)\z/i ) );
                return 1 if ref $v eq 'HASH' && _status_down( { realtime => $v->{state} // $v->{status} // '' } );
            }
            return 1 if _status_down($v);
        }
    }
    elsif ( ref $node eq 'ARRAY' ) { return 1 if grep { _status_down($_) } @$node; }
    return 0;
}
sub _status {
    my ($port) = @_;
    my ( $code, $body ) = _http( $port, '/system/status' );
    my $json = eval { JSON::PP->new->decode($body) };
    return ( $code, $json, $body );
}
sub _serve_check {
    my ( $ws, $seconds ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($ws);
        if ( $sock && defined $status && $status =~ /101/ ) {
            Local::WebSocketProbe::ws_send_text( $sock, 'ws:cmd@d2.ws.status' );
            my $until = time() + 3;
            while ( time() < $until ) {
                my ( $op, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
                if ( defined $payload && $payload =~ /d2\.ws\.status/ ) { close $sock; return 1; }
            }
        }
        close $sock if $sock;
        sleep 0.25;
    }
    return 0;
}

my $sessions = $paths->sessions_root;
make_path($sessions) if !-d $sessions;
my $seam = File::Spec->catfile( $sessions, 'ws-setup-fail' );
open my $sf, '>', $seam or die "seam: $!"; close $sf;
my $log = $files->dashboard_log . '.stderr';
my $offset = -f $log ? -s $log : 0;
my $http = Local::WebSocketProbe::free_port();
my $ws   = Local::WebSocketProbe::free_port();
ok( !_accepting($ws), 'premise: the realtime port is free - this failure is not a held port' );

my ( $runtime, $pid, $error ) = _start( $http, $ws );
ok( $pid, 'companion fails: the web start still reports a running service' )
  or diag "start_web failed: $error";
my ( $code, $json, $body ) = $pid ? _status($http) : ( 0, undef, '' );
is( $code, 200, 'companion fails: /system/status answers 200 - the dashboard is usable' );
ok( ref $json eq 'HASH', 'companion fails: status is real JSON, not an error page' )
  or diag substr( $body, 0, 300 );
ok( !_accepting($ws), 'companion fails: no bound, accepting, unserved realtime listener stands' );

# Loud in the log: realtime named down, cause carried.
my $new_log = '';
my $until = time() + 10;
while ( time() < $until ) {
    if ( -f $log && open my $lf, '<', $log ) {
        seek $lf, $offset, 0; local $/; $new_log = <$lf> // ''; close $lf;
    }
    last if $new_log =~ /realtime/i && $new_log =~ /\bdown\b/i;
    sleep 0.25;
}
ok( $new_log =~ /realtime[^\n]*\bdown\b|\bdown\b[^\n]*realtime/i,
    'companion fails: the log names realtime down in words, not a quiet did-not-start' )
  or diag "log since start: $new_log";
ok( $new_log =~ /ws-setup-fail|setup failed/i,
    'companion fails: the log carries the setup cause beside the down word' )
  or diag "log since start: $new_log";
ok( $json && _status_down($json),
    'companion fails: /system/status names realtime down - silence or a bare port does not pass' )
  or diag substr( $body, 0, 500 );

# Cause removed while the web stands: no silent recovery.
unlink $seam;
sleep 6;
ok( !_accepting($ws) && !_serve_check( $ws, 3 ),
    'no self-recovery: with the cause gone, realtime does not revive inside the standing serve' );
my ( $code2, $json2 ) = _status($http);
ok( $code2 == 200 && $json2 && _status_down($json2),
    'no self-recovery: status still names realtime down while the web stays usable' );

# Recovery only by stop/start.
eval { $runtime->stop_web } if $pid;
ok( !$pid || !kill( 0, $pid ), 'recovery: the degraded serve stops clean' );
my $http2 = Local::WebSocketProbe::free_port();
my $ws2   = Local::WebSocketProbe::free_port();
my ( $runtime2, $pid2, $error2 ) = _start( $http2, $ws2 );
ok( $pid2, 'recovery: a fresh start reports a running service' ) or diag "start: $error2";
ok( $pid2 && _serve_check( $ws2, 30 ),
    'recovery: stop/start restores realtime - handshake and first status frame' );
my ( $code3, $json3, $body3 ) = $pid2 ? _status($http2) : ( 0, undef, '' );
ok( $code3 == 200 && $json3 && !_status_down($json3),
    'recovery: status no longer names realtime down' ) or diag substr( $body3, 0, 500 );
eval { $runtime2->stop_web } if $pid2;
ok( !$pid2 || !kill( 0, $pid2 ), 'recovery: the recovered serve is stopped at the end' );

__END__

=head1 NAME

t/1236-issue595-companion-fails-web-serves.t - companion start
failure serves the web with realtime named down

=head1 DESCRIPTION

Michael's ruling of 19 Dec 2026, option 2, for issue 595: a
companion that fails to start, not on a held port, leaves the
dashboard usable with realtime named down in the log and in
/system/status, recovered only by stop/start. Held port stays
the loud staging failure pinned elsewhere.

=head1 WHY

Failing the whole dashboard for a realtime fault loses the web
for the stream's sake; serving quietly is the silent loss the
ticket exists to end. The down word in log and status, and no
self-recovery, are the contract between those.

=head1 WHEN TO USE

When companion spawn, setup failure, staging verdicts or the
status payload change.

=head1 HOW TO USE

Run with prove in the usual way; one fixture home, real
background serves on free loopback ports, bounded waits,
cleanup on every path.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1236-issue595-companion-fails-web-serves.t

=head1 EXPECTED STATE

At the 595 implementation all cells pass threaded and
threadless alike. At the pins' master the web already serves
through the warning, so usability and recovery cells hold,
while the log down word and the status down field red.

=cut
