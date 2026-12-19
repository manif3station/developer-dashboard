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
# field spelling is invented, but the state is parsed, never
# substring-matched (Iris pin attack fault 4, 19 Dec 2026: the
# first parser matched "not down" as down, and recovery passed
# on the field merely vanishing). _status_state answers up, down,
# conflicting or undef: a negated up word ("not up", "not
# running") is down, a negated down word ("not down", "no longer
# down") is no verdict at all - never down, and never the
# explicit up recovery must carry - polarity fields
# (realtime_up, companion_running, realtime_down) are read with
# their truth value, ports, pids, uptimes and last-error fields
# are not state, and up and down standing together is
# conflicting and reds either judgement. Down cells require the
# state to be down; recovery requires an explicit up or running
# field, so a status that simply drops the field reds. The last
# cell holds the parser itself to that table. The log must name realtime
# down in words: today's "companion did not start" warning over a
# serving web is exactly the quiet shape the ruling replaces, and
# a status with no realtime word at all reds beside it.
#
# No thread guard, by design as in t/1231-t/1235: threadless is
# deciding and a skip is never a pass. Every wait bounded.
#
# RED RECORD, threaded Linux at e782b8623 plus the pin-attack
# fixes, 19 Dec 2026, 16 cells, 4 red, 0 skip, 75 seconds:
# 6 (the log says only "Dashboard websocket companion did not
# start", no realtime-down line), 8 and 10 (parsed status state
# none - /system/status carries an icon map with down and running
# words in it and no realtime field, and the parser rightly reads
# none of that as state), and 14, red now by design (recovery
# serves, but no explicit up or running field stands; the first
# shape greened this cell vacuously). Green and load-bearing:
# usable 200, no listener, cause in the log, no self-recovery,
# both bounded stop cells, stop/start serving again, and cell 16,
# the parser table. Windows and threadless unrun at this head.

plan tests => 16;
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
# Status state, parsed rather than substring-matched. Returns
# 'up', 'down', 'conflicting' or undef (no state field at all).
sub _classify_state_text {
    my ($text) = @_;
    return undef if !defined $text;
    $text = lc $text;
    $text =~ s/n['\x{2019}]t\b/ not/g;
    $text =~ s/[^a-z0-9]+/ /g;
    my $down_words = qr/(?:down|failed|failure|unavailable|offline|off|stopped|dead|crashed|missing)/;
    my $up_words   = qr/(?:up|running|available|online|ok|healthy|serving|started|ready)/;
    my %seen;

    # Negations first, and removed, so their word cannot be read
    # again unnegated: "not running" is down; "not down" and "no
    # longer down" are no verdict - not down, and not an explicit
    # up either.
    $text =~ s{\b(?:no longer|not|never|no)\s+(?:currently\s+|yet\s+|still\s+)?($up_words|$down_words)\b}
              { $seen{down} = 1 if $1 =~ /\A$up_words\z/; ' ' }ge;
    $seen{down} = 1 if $text =~ /\b$down_words\b/;
    $seen{up}   = 1 if $text =~ /\b$up_words\b/;
    return 'conflicting' if $seen{up} && $seen{down};
    return 'up'          if $seen{up};
    return 'down'        if $seen{down};
    return undef;
}

# A polarity key says which state its truth value asserts:
# realtime_up, companion_running, realtime_down. A not/never in
# the key itself flips it, so realtime_not_running true is down.
sub _key_polarity {
    my ($key) = @_;
    my $polarity;
    $polarity = 'up'
      if $key =~ /(?:\A|_)(?:up|running|available|online|ok|healthy|serving|ready)\z/;
    $polarity = 'down'
      if $key =~ /(?:\A|_)(?:down|failed|unavailable|offline|stopped|dead)\z/;
    return undef if !$polarity;
    if ( $key =~ /(?:\A|_)(?:not|never)_/ ) {
        $polarity = $polarity eq 'up' ? 'down' : 'up';
    }
    return $polarity;
}

sub _value_truth {
    my ($value) = @_;
    return undef if !defined $value;
    return $value ? 1 : 0 if ref $value eq 'JSON::PP::Boolean';
    return undef if ref $value;
    return 1 if $value =~ /\A(?:1|true|yes|on)\z/i;
    return 0 if $value =~ /\A(?:0|false|no|off)\z/i;
    return undef;
}

sub _status_verdicts {
    my ( $node, $in_realtime, $verdicts ) = @_;
    if ( ref $node eq 'ARRAY' ) {
        _status_verdicts( $_, $in_realtime, $verdicts ) for @$node;
        return;
    }
    return if ref $node ne 'HASH';
    for my $key ( sort keys %$node ) {
        my $value = $node->{$key};
        my $lk    = lc $key;
        my $named = $lk =~ /realtime|companion|websocket/ ? 1 : 0;

        # Not state, however they are spelled: a bare port, a pid,
        # an uptime, and above all a last-error field, whose
        # "companion failed" must not red a companion now up.
        # (No bare /time/ here - realtime itself contains it.)
        my $excluded = $lk =~ /(?:port|pid|url|host|address|version|uptime|error|reason|cause|message|log|detail|count|seconds|path|generation|token|since|timestamp|_time\z|_at\z)/ ? 1 : 0;
        if ( ref $value eq 'HASH' || ref $value eq 'ARRAY' ) {
            _status_verdicts( $value, $excluded ? 0 : ( $in_realtime || $named ), $verdicts );
            next;
        }
        next if $excluded;
        my $context_state = $in_realtime
          && ( $lk =~ /\A(?:state|status|health|condition|mode)\z/ || _key_polarity($lk) );
        next if !$named && !$context_state;
        my $polarity = _key_polarity($lk);
        if ($polarity) {
            my $truth = _value_truth($value);
            if ( defined $truth ) {
                push @$verdicts,
                  $truth ? $polarity : ( $polarity eq 'up' ? 'down' : 'up' );
                next;
            }
        }
        next if ref $value || !defined $value;
        my $state = _classify_state_text($value);
        next if !defined $state;
        push @$verdicts, $state eq 'conflicting' ? ( 'up', 'down' ) : $state;
    }
    return;
}

sub _status_state {
    my ($node) = @_;
    my @verdicts;
    _status_verdicts( $node, 0, \@verdicts );
    my %seen = map { $_ => 1 } @verdicts;
    return 'conflicting' if $seen{up} && $seen{down};
    return 'up'          if $seen{up};
    return 'down'        if $seen{down};
    return undef;
}

# The log's down word, line by line, with the same negation
# refusal: "realtime is not down" names nothing down. Longer
# log lines are not run through the status classifier - "realtime
# down, dashboard still serving" is a true down line, not a
# conflicting field value.
sub _log_names_realtime_down {
    my ($log) = @_;
    for my $line ( split /\n/, $log // '' ) {
        next if $line !~ /realtime/i || $line !~ /\bdown\b/i;
        next if $line =~ /\b(?:no longer|not|never)\s+(?:currently\s+|yet\s+|still\s+)?down\b/i;
        return 1;
    }
    return 0;
}

# A serve is stopped only when its process is gone and neither
# port accepts, polled inside the bound. POSIX decides the
# process by kill 0 (a zombie still answers it, which is right:
# stop must reap). Windows never decides by kill 0, which does
# not reliably report a real process there (Iris fault 4): the
# tasklist census must list no such pid, and the HTTP and
# realtime ports must both refuse. Limits, named: an unread
# tasklist census proves nothing and reds the cell rather than
# passing it; a pid reused inside the window, or a stranger
# taking a freed port inside it, reds a correct stop - both are
# named in the diagnostic, neither is silently forgiven. Windows
# is unrun at this head; the proof leg judges this road.
sub _pid_standing_windows {
    my ($pid) = @_;
    open my $fh, '-|', 'tasklist', '/FI', "PID eq $pid", '/FO', 'CSV', '/NH'
      or return undef;
    my $out = do { local $/; <$fh> } // '';
    close $fh;
    return undef if $? != 0;
    return $out =~ /"\Q$pid\E"/ ? 1 : 0;
}

sub _serve_stopped_within {
    my ( $pid, $http, $ws, $seconds ) = @_;
    return ( 0, 'no pid was ever reported, so no stop can be proven' ) if !$pid;
    my $deadline = time() + $seconds;
    my $detail   = 'not sampled';
    while (1) {
        my $gone;
        if ( $^O eq 'MSWin32' ) {
            my $standing = _pid_standing_windows($pid);
            $gone   = defined $standing && !$standing;
            $detail = !defined $standing ? 'tasklist census unread - stop not proven'
              : $standing ? "tasklist still lists pid $pid"
              :             "tasklist lists no pid $pid";
        }
        else {
            my $alive = kill( 0, $pid );
            $alive  = 1 if !$alive && $!{EPERM};
            $gone   = !$alive;
            $detail = $alive ? "pid $pid still answers kill 0" : "pid $pid is gone";
        }
        if ($gone) {
            my $http_open = _accepting($http);
            my $ws_open   = _accepting($ws);
            return ( 1, "$detail, neither port accepts" ) if !$http_open && !$ws_open;
            $detail .= ', but ' . join( ' and ',
                ( $http_open ? "HTTP port $http still accepts" : () ),
                ( $ws_open   ? "realtime port $ws still accepts" : () ) );
        }
        return ( 0, $detail ) if time() >= $deadline;
        sleep 0.25;
    }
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
    last if _log_names_realtime_down($new_log);
    sleep 0.25;
}
ok( _log_names_realtime_down($new_log),
    'companion fails: the log names realtime down in words, not a quiet did-not-start and not a negated down' )
  or diag "log since start: $new_log";
ok( $new_log =~ /ws-setup-fail|setup failed/i,
    'companion fails: the log carries the setup cause beside the down word' )
  or diag "log since start: $new_log";
ok( $json && ( _status_state($json) // '' ) eq 'down',
    'companion fails: /system/status state parses as down - silence, a bare port, a negated down or a conflicting field does not pass' )
  or diag 'parsed state: ' . ( $json ? ( _status_state($json) // 'none' ) : 'no json' )
  . '; status: ' . substr( $body, 0, 500 );

# Cause removed while the web stands: no silent recovery.
unlink $seam;
sleep 6;
ok( !_accepting($ws) && !_serve_check( $ws, 3 ),
    'no self-recovery: with the cause gone, realtime does not revive inside the standing serve' );
my ( $code2, $json2 ) = _status($http);
ok( $code2 == 200 && $json2 && ( _status_state($json2) // '' ) eq 'down',
    'no self-recovery: status state still parses as down while the web stays usable' )
  or diag 'parsed state: ' . ( $json2 ? ( _status_state($json2) // 'none' ) : 'no json' );

# Recovery only by stop/start.
eval { $runtime->stop_web } if $pid;
my ( $stopped, $stopped_detail ) = _serve_stopped_within( $pid, $http, $ws, 10 );
ok( $stopped,
    'recovery: the degraded serve stops clean inside 10 seconds - process gone by the platform census, neither port accepts' )
  or diag $stopped_detail;
my $http2 = Local::WebSocketProbe::free_port();
my $ws2   = Local::WebSocketProbe::free_port();
my ( $runtime2, $pid2, $error2 ) = _start( $http2, $ws2 );
ok( $pid2, 'recovery: a fresh start reports a running service' ) or diag "start: $error2";
ok( $pid2 && _serve_check( $ws2, 30 ),
    'recovery: stop/start restores realtime - handshake and first status frame' );
my ( $code3, $json3, $body3 ) = $pid2 ? _status($http2) : ( 0, undef, '' );
ok( $code3 == 200 && $json3 && ( _status_state($json3) // '' ) eq 'up',
    'recovery: status carries an explicit up or running field - the down field merely vanishing, or a not-down, does not pass' )
  or diag 'parsed state: ' . ( $json3 ? ( _status_state($json3) // 'none' ) : 'no json' )
  . '; status: ' . substr( $body3, 0, 500 );
eval { $runtime2->stop_web } if $pid2;
my ( $stopped2, $stopped2_detail ) = _serve_stopped_within( $pid2, $http2, $ws2, 10 );
ok( $stopped2,
    'recovery: the recovered serve is stopped at the end inside 10 seconds - process gone by the platform census, neither port accepts' )
  or diag $stopped2_detail;

# The parser the cells above turn on, held to its own table, so a
# later edit cannot quietly restore the substring match Iris
# faulted. This is the one harness cell in the file.
my @parser_cases = (
    [ { realtime => 'down' },                'down' ],
    [ { realtime => 'not down' },            undef ],
    [ { realtime => 'no longer down' },      undef ],
    [ { realtime => 'not up' },              'down' ],
    [ { realtime => 'not running' },         'down' ],
    [ { realtime => 'failed to start' },     'down' ],
    [ { realtime => 'up' },                  'up' ],
    [ { companion => { state => 'running' } }, 'up' ],
    [ { realtime_up => JSON::PP->new->decode('false') }, 'down' ],
    [ { realtime_down => 1 },                'down' ],
    [ { realtime_down => 0 },                'up' ],
    [ { websocket_port => 1234 },            undef ],
    [ {},                                    undef ],
    [ { realtime => 'down', companion => 'running' }, 'conflicting' ],
    [ { realtime_last_error => 'companion failed', realtime => 'up' }, 'up' ],
    [ { realtime => "isn't running" },       'down' ],
);
my @parser_wrong;
for my $i ( 0 .. $#parser_cases ) {
    my ( $input, $want ) = @{ $parser_cases[$i] };
    my $got = _status_state($input);
    push @parser_wrong,
      'case ' . ( $i + 1 ) . ': want ' . ( $want // 'none' ) . ', got ' . ( $got // 'none' )
      if ( $got // '' ) ne ( $want // '' );
}
ok( !@parser_wrong,
    'parser: negations, polarity fields, bare ports, silence, conflict and last-error parse as the table says' )
  or diag join( '; ', @parser_wrong );

__END__

=head1 NAME

t/1236-issue595-companion-fails-web-serves.t - issue 595 option 2: a companion that fails to start serves the web with realtime named down, recovered only by stop/start

=head1 PURPOSE

Pins Michael's ruling of 19 Dec 2026, option 2, for issue 595: a
companion that fails to start, where the failure is not a held
realtime port, does not take the dashboard down. The web serves
and stays usable, no bound and unserved realtime listener stands,
realtime is named down loudly in the log with its cause and in
/system/status, removing the cause revives nothing inside the
standing serve, and stop/start alone recovers realtime, with
status then carrying an explicit up or running field. The status
state is parsed, never substring-matched: a negated up word is
down, a negated down word is no verdict, and a field that simply
vanishes passes nothing. The held-port road stays the loud
staging failure pinned in t/1231 and is not repeated here.

=head1 WHY IT EXISTS

Failing the whole dashboard for a realtime fault loses the web
for the stream's sake, and serving quietly is the silent loss
the ticket exists to end: today's "companion did not start"
warning over a serving web, with a status carrying no realtime
word at all, is exactly the shape the ruling replaces. The down
word in log and status, no self-recovery once the cause goes
away, and an explicit up after stop/start are the contract
between those two failures. A substring parser would green
"not down" as down and green a recovery whose status field had
merely disappeared, so the parser is held to its own table in
the last cell.

=head1 WHEN TO USE

Run it when companion spawn, setup failure, staging verdicts,
the status payload, the serve log or stop/start changes, and on
the threadless Mac leg, which judges this file with no thread
guard. A skip is never a pass here; there are no skips.

=head1 HOW TO USE

  prove -lv t/1236-issue595-companion-fails-web-serves.t

One fixture home and real background serves on free loopback
ports, through the product's own start, log and HTTP status.
The failure is staged with the standing ws-setup-fail seam in
the sessions root on a free realtime port, so the failure judged
cannot be a held port wearing another name. Every wait is
bounded and reds a cell rather than hanging a leg; a stop is
proven inside 10 seconds by the process being gone (kill 0 on
POSIX, the tasklist census on Windows, never kill 0 there) with
neither port accepting. Cleanup runs on every path.

=head1 WHAT USES IT

The issue 595 workflow: Maya pins, a cross-pair tester attacks
the pins, Felix implements the companion without changing
tests, Maya hostile-reads, and the proofs run it on every leg
with the threadless Mac deciding. Nothing in the product uses
this file; it is a test.

=head1 EXAMPLES

A status of {"realtime":"down"} passes the down cells and
{"realtime":"not down"} passes neither down nor recovery,
because a negated down is no verdict; {"realtime_up":false} is
down, {"companion":{"state":"running"}} is the explicit up
recovery needs, and a status that drops the field altogether
reds recovery however well realtime serves.

=head1 EXPECTED STATE

At the 595 implementation all 16 cells pass, threaded and
threadless alike. At the pins' master the web already serves
through the warning, so usability, no-listener, no-self-recovery
and the serving half of recovery hold, while the log down word,
both status down cells and the explicit-up cell red - that last
one by design since the pin attack, where it once greened
vacuously on a field that never existed. The exact run stands
in the header red record. Windows is unrun at this head; its
tasklist stop road is judged on the proof leg.

=cut
