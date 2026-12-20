use strict;
use warnings;
$SIG{PIPE} = 'IGNORE';
use Test::More;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Select ();
use IO::Socket::INET ();
use JSON::PP ();
use POSIX qw(WNOHANG);
use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );
use Time::HiRes qw(sleep time);
use Local::WebSocketProbe ();
require Developer::Dashboard::Collector;
require Developer::Dashboard::CollectorRunner;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::IndicatorStore;
require Developer::Dashboard::RuntimeManager;
require Developer::Dashboard::WebSocket;

# Issue 595 Phase 1 (a), lifecycle faults 1-4 and the lifecycle
# half of 8 from Maya's hostile read a7c8ea7eb7c3, as adjudicated
# by Ryan 20 Dec 2026 (adjudication-595-hostile-a7c8ea7): mid-serve
# companion death loud inside 10 seconds in a REAL standing serve
# with no test-side pump (producer_count is forbidden in the
# deciding cells, and no HTTP request is made during the bound
# either, so only the serve's own tick can notice; the log file and
# the operating system census are the only observations), stop
# success only on proven exit and reap, the ready-plus-EOF race,
# internal supervision gone whole (loop exit or throw tears the
# producers down, is loud, the companion exits, recovery is
# stop/start only, no restart cycles; per-client containment
# stays), 10 second bounds for blocked and sleeping companions,
# no control descriptors in web workers or producers, the whole
# generation config frozen beyond web_settings, and STDOUT off the
# control channel. Michael's option 2 (19 Dec 2026 21:44 GMT)
# governs: web usable, realtime down loud in log and
# /system/status, no self-recovery.
#
# One down line per death is pinned deliberately: a restart cycle
# that dies repeatedly, or a tick that warns every slice, both
# stand as extra realtime-down lines, and the census alone could
# miss a cycle between samples. The line is judged with the t/1236
# negation refusal; status with the t/1236 parser, never a
# substring.
#
# SIGSTOP is NOT pinned as a 10 second death, by adjudication: an
# operating-system-suspended process can run no code, so no EOF
# check can fire in it. That is a documented engineering exception
# (Felix papers it); blocked, sleeping and setup-blocked
# companions, which can run an alarm or tick, are pinned instead.
#
# TEST SEAMS OWED BY FELIX (named faults, not skips; none of these
# exists at cf4e6cabb54d, so every cell that turns on one reds on
# its marker premise, and deciding cells conjoin the marker so a
# missing seam can never green vacuously). All are files in the
# sessions root beside the standing ws-setup-fail / ws-setup-block
# / ws-force-exit seams, and markers are written by the companion:
#  - ws-exit-after-ready: after the ready frame is flushed whole,
#    write ws-exit-after-ready.done carrying "pid port", then exit
#    at once without serving. Stages crash-just-after-ready.
#  - ws-ignore-stop: present from start, the companion writes
#    ws-ignore-stop.active when the loop starts, ignores TERM, and
#    on a stop frame writes ws-ignore-stop.seen and keeps serving
#    its producers. KILL / held-handle termination still ends it.
#  - ws-stopped-standing: on a stop frame write
#    ws-stopped-standing.seen, send a stopped frame with no
#    failures, ignore TERM, and keep standing with producers up.
#    This is the hostile stopped-frame-plus-standing shape.
#  - ws-hello-block: content is seconds; after reading the hello
#    and before the starting frame, write ws-hello-block.active
#    and sleep that long. Judges setup_seconds including hello.
#  - ws-loop-block: content is seconds; once per generation, when
#    the loop sees it, write ws-loop-block.active and sleep that
#    long inside the loop. A sleeping companion must still die on
#    parent death inside 10 seconds, so the EOF check must run in
#    that state (alarm or tick), not only at slice boundaries.
#  - ws-loop-throw: when the loop sees it, write ws-loop-throw.seen
#    and throw a named serving-loop error, escaping slice
#    containment. Teardown of the standing state is the product's
#    job, not the seam's.
#  - ws-stray-stdout: once, after ready, print a stray line to
#    STDOUT by name (not the selected handle), flush it, and write
#    ws-stray-stdout.done. With STDOUT moved off the channel this
#    is harmless; on the channel it corrupts frames.
# A stop whose escalation signals cannot be sent at all (identity
# or permission failure inside _signal_companion) has no honest
# staging here: KILL ends even a stopped process, and a seam that
# disables the parent's own signals would be a product brake on
# the safety road itself. The observable contract is pinned
# instead - success only over a proven, reaped exit, escalation
# is a loud failure with the record kept and the verdict repeated,
# producers never orphaned - and the signal-return and
# exception-is-not-exited halves are named for the hostile read.
#
# Limits, named: the descriptor census is /proc on Linux and lsof
# on macOS (lsof missing there reds, never skips); Windows handle
# census and the job-object wedged-parent-kill are the Windows
# seat's file, so those cells skip by name on Windows and are
# never passes. Collector inventory is live data, not generation
# config: frozen here means web settings plus every timing scalar,
# and a companion that froze collector discovery would drift the
# stream from /system/status. No thread guard: threadless decides.
# Every wait bounded; identity (listener owner, parent, start
# stamp where the platform shows it) rechecked before any signal;
# only this file's own processes are ever signalled.
#
# RED RECORD, threaded Linux cf4e6cabb54d, 20 Dec 2026, 10
# subtests, 90 cells, 38 red, 52 green, 0 skip, 400 seconds under
# sibling load (first run 301s). Cell by cell:
# 1: 4 red (both web workers hold both control pipes - holders
# named), 6 and 10 red (companion killed outright, log empty at
# 10.0s, 0 down lines: fault 1 staged real). Green and narrowing
# the hostile claim: 7 (the Starman master reaps the child, no
# zombie stands on Linux) and 8 (status kill-0 downgrade reads
# down once reaped) - the loud log, not status, is what nobody
# pumps. 9, 11-13 green.
# 2: 5,6,9,10 red (force-exit: companion still S inside its
# supervisor, no down line, status still up). 7 green (loop
# teardown does kill the producer), 8 green this run and red in
# the first - cycle listener samples are brief, cell 5 decides.
# 3: 3-9 red, ws-loop-throw seam absent. 4: 3,5,7,8 red,
# ws-ignore-stop absent (stop clean today, so the conjoined
# deciding cells red, never vacuous). 5: 4,6,7 red,
# ws-stopped-standing absent. 6: 1,2,3,5,6 red,
# ws-exit-after-ready absent. 7: 1-5 red, ws-hello-block absent.
# 8: 4 red REAL (setup-blocked companion state S 10s after parent
# kill -9, its 40s sleep unbroken), 6 and 8 red (ws-loop-block
# absent). 9: all 9 green - frozen scalars already hold on
# cf4e6cab, regression pin. 10: 2-5 red, ws-stray-stdout absent
# (count 1 shows the harness itself works).
# Windows and Mac unrun; threadless unrun.

plan tests => 10;
my $WINDOWS = $^O eq 'MSWin32' ? 1 : 0;
my $SCRATCH = tempdir( CLEANUP => 1 );
my $JSON    = JSON::PP->new->allow_nonref;
my $REPO    = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $home    = Local::WebSocketProbe::make_home();
$ENV{HOME} = $home;
$ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => Developer::Dashboard::Collector->new( paths => $paths ),
    files => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths => $paths );
my $LOG = $files->dashboard_log . '.stderr';
my @SERVERS;
my @RUNTIMES;
my %CHILDREN;
my %REAPED;
my @STAGED;
END {
    for my $s (@SERVERS)  { eval { $s->stop } }
    for my $r (@RUNTIMES) { eval { $r->stop_web } }
    for my $pid ( keys %CHILDREN, @STAGED ) {
        next if !defined $pid || $REAPED{$pid} || $pid == $$;
        kill 9, $pid if kill( 0, $pid );
    }
}

# Producer fixtures, the t/1234 shape.
{
    my $cli = File::Spec->catdir( $paths->skill_root('wsfixture'), 'cli' );
    make_path($cli);
    my %cmd = (
        lines => "print 'pid ', \$\$, \"\\n\";\nfor my \$i (1..600) { print \"line \$i\\n\"; select(undef,undef,undef,0.2); }\n",
        stubborn => "\$SIG{TERM}='IGNORE';\nprint 'pid ', \$\$, \"\\n\";\nfor my \$i (1..600) { print \"stubborn \$i\\n\"; sleep 1; }\n",
    );
    for my $name ( keys %cmd ) {
        my $p = File::Spec->catfile( $cli, $name );
        open my $fh, '>', $p or die "fixture $name: $!";
        print {$fh} "#!$^X\nuse strict; use warnings;\n\$| = 1;\n" . $cmd{$name};
        close $fh;
        chmod 0755, $p;
    }
}

sub _bounded {
    my ( $seconds, $code ) = @_;
    my $began = time();
    my $result;
    my $ok = eval {
        local $SIG{ALRM} = sub { die "bound of $seconds seconds reached\n" };
        alarm($seconds);
        $result = $code->();
        alarm(0);
        1;
    };
    my $error = $@ || '';
    alarm(0);
    return ( $ok ? 1 : 0, $result, $error, time() - $began );
}
sub _alive {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid <= 0;
    return 1 if kill( 0, $pid );
    return $!{EPERM} ? 1 : 0;
}
sub _state {
    my ($pid) = @_;
    return undef if $WINDOWS || !$pid;
    if ( open my $fh, '<', "/proc/$pid/stat" ) {
        my $s = do { local $/; <$fh> }; close $fh;
        return $1 if defined $s && $s =~ /\) (\S) /;
        return undef;
    }
    local $?;
    my $s = qx{ps -p $pid -o state= 2>/dev/null};
    $s =~ s/\s+//g if defined $s;
    return defined $s && length $s ? substr( $s, 0, 1 ) : undef;
}
# Producer gone: dead or an uncollected zombie (t/1234). Companion
# cells use _alive alone, because there the zombie is the defect.
sub _gone { my ($pid) = @_; return 1 if !_alive($pid); return ( _state($pid) // '' ) eq 'Z' ? 1 : 0 }
sub _within {
    my ( $seconds, $check ) = @_;
    my $began = time(); my $deadline = $began + $seconds;
    while (1) {
        return ( 1, time() - $began ) if $check->();
        return ( 0, time() - $began ) if time() >= $deadline;
        sleep 0.1;
    }
}
sub _bindable {
    my ($port) = @_;
    return 0 if !$port;
    my %a = ( LocalAddr => '127.0.0.1', LocalPort => $port, Listen => 1, Proto => 'tcp' );
    $a{ReuseAddr} = 1 if !$WINDOWS;
    my $s = IO::Socket::INET->new(%a);
    return 0 if !$s; close $s; return 1;
}
sub _accepting {
    my $s = IO::Socket::INET->new( PeerAddr => '127.0.0.1', PeerPort => $_[0],
        Proto => 'tcp', Timeout => 2 );
    return 0 if !$s; close $s; return 1;
}
sub _listener_owners {
    my ($port) = @_;
    return () if !$port;
    if ($WINDOWS) {
        open my $fh, '-|', 'netstat', '-ano', '-p', 'TCP' or return ();
        my @o;
        while ( my $l = <$fh> ) {
            push @o, $2 + 0 if $l =~ /\A\s*TCP\s+\S+:(\d+)\s+\S+\s+LISTENING\s+(\d+)/i && $1 == $port;
        }
        close $fh; my %s; return grep { !$s{$_}++ } @o;
    }
    if ( -f '/proc/net/tcp' ) {
        my %inode;
        for my $t ( '/proc/net/tcp', '/proc/net/tcp6' ) {
            open my $fh, '<', $t or next;
            while ( my $l = <$fh> ) {
                my @f = split ' ', $l;
                next if @f < 10 || $f[3] ne '0A';
                my ( undef, $hp ) = split /:/, $f[1];
                next if !defined $hp || hex($hp) != $port;
                $inode{ $f[9] } = 1;
            }
            close $fh;
        }
        return () if !%inode;
        my @o;
        opendir my $proc, '/proc' or return ();
        my @pids = grep { /\A\d+\z/ } readdir $proc; closedir $proc;
        for my $pid (@pids) {
            opendir my $fds, "/proc/$pid/fd" or next;
            my @fds = readdir $fds; closedir $fds;
            for my $fd (@fds) {
                my $t = readlink "/proc/$pid/fd/$fd";
                if ( defined $t && $t =~ /\Asocket:\[(\d+)\]\z/ && $inode{$1} ) { push @o, $pid + 0; last }
            }
        }
        return @o;
    }
    my ($lsof) = grep { -x } ( '/usr/sbin/lsof', '/usr/bin/lsof', '/opt/homebrew/bin/lsof' );
    return () if !$lsof;
    open my $fh, '-|', $lsof, '-nP', "-iTCP:$port", '-sTCP:LISTEN', '-t' or return ();
    my @o;
    while ( my $l = <$fh> ) { push @o, $1 + 0 if $l =~ /\A(\d+)\s*\z/ }
    close $fh; my %s; return grep { !$s{$_}++ } @o;
}
# Identity stamp: parent plus start time where the platform shows
# it. Rechecked unchanged before this file signals anyone.
sub _identity {
    my ($pid) = @_;
    return undef if !$pid || $WINDOWS;
    if ( open my $fh, '<', "/proc/$pid/stat" ) {
        my $s = do { local $/; <$fh> }; close $fh;
        return undef if !defined $s || $s !~ /\) (.*\S)\s*\z/s;
        my @f = split ' ', $1;
        return join ':', $pid, $f[1] // '', $f[19] // '';
    }
    local $?;
    my $s = qx{ps -p $pid -o ppid=,lstart= 2>/dev/null};
    return undef if !defined $s || $s !~ /\S/;
    $s =~ s/\s+/ /g; return "$pid $s";
}
sub _ppid_of { my $i = _identity( $_[0] ); return undef if !defined $i; return $1 + 0 if $i =~ /\A\d+[: ](\d+)/; return undef }
sub _children_of {
    my ($parent) = @_;
    return () if $WINDOWS || !$parent;
    my @kids;
    if ( -d '/proc' ) {
        opendir my $proc, '/proc' or return ();
        my @pids = grep { /\A\d+\z/ } readdir $proc; closedir $proc;
        for my $pid (@pids) { push @kids, $pid + 0 if ( _ppid_of($pid) // -1 ) == $parent }
        return @kids;
    }
    local $?;
    for my $l ( qx{ps -axo pid=,ppid= 2>/dev/null} ) {
        push @kids, $1 + 0 if $l =~ /\A\s*(\d+)\s+(\d+)/ && $2 == $parent;
    }
    return @kids;
}
# Pipe identities a process holds. $fds limits to named descriptor
# numbers (the companion's 0 and 1 are the control channel).
# Undef where no census can be read - a red, never a pass.
sub _pipe_ids {
    my ( $pid, $fds ) = @_;
    return undef if $WINDOWS || !$pid;
    if ( -d "/proc/$pid/fd" ) {
        opendir my $d, "/proc/$pid/fd" or return undef;
        my @names = grep { /\A\d+\z/ } readdir $d; closedir $d;
        my %ids;
        for my $fd (@names) {
            next if $fds && !$fds->{$fd};
            my $t = readlink "/proc/$pid/fd/$fd";
            $ids{$1} = 1 if defined $t && $t =~ /\Apipe:\[(\d+)\]\z/;
        }
        return \%ids;
    }
    my ($lsof) = grep { -x } ( '/usr/sbin/lsof', '/usr/bin/lsof', '/opt/homebrew/bin/lsof' );
    return undef if !$lsof;
    local $?;
    my $out = qx{$lsof -nP -p $pid -FftDin 2>/dev/null};
    return undef if !defined $out || $out eq '';
    my ( %ids, %cur );
    my $flush = sub {
        return if ( $cur{t} // '' ) ne 'PIPE';
        my ($fd) = ( $cur{f} // '' ) =~ /\A(\d+)/;
        return if $fds && !( defined $fd && $fds->{$fd} );
        $ids{ join ':', $cur{D} // '', $cur{i} // '', $cur{n} // '' } = 1;
    };
    for my $l ( split /\n/, $out ) {
        my ( $k, $v ) = $l =~ /\A(.)(.*)\z/ or next;
        if ( $k eq 'f' ) { $flush->(); %cur = ( f => $v ) }
        else { $cur{$k} = $v }
    }
    $flush->();
    return \%ids;
}
sub _seam_path { File::Spec->catfile( $paths->sessions_root, $_[0] ) }
sub _plant {
    my ( $name, $content ) = @_;
    make_path( $paths->sessions_root ) if !-d $paths->sessions_root;
    my $p = _seam_path($name);
    open my $fh, '>', $p or die "plant $name: $!";
    print {$fh} $content if defined $content;
    close $fh; return $p;
}
sub _clear_seams {
    for my $n (qw(ws-setup-fail ws-setup-block ws-force-exit ws-exit-after-ready
        ws-exit-after-ready.done ws-ignore-stop ws-ignore-stop.active ws-ignore-stop.seen
        ws-stopped-standing ws-stopped-standing.seen ws-hello-block ws-hello-block.active
        ws-loop-block ws-loop-block.active ws-loop-throw ws-loop-throw.seen
        ws-stray-stdout ws-stray-stdout.done)) { unlink _seam_path($n) }
}
sub _marker { my $p = _seam_path( $_[0] ); return undef if !-f $p;
    open my $fh, '<', $p or return undef; my $c = do { local $/; <$fh> }; close $fh; return $c // '' }
sub _log_offset { -f $LOG ? -s $LOG : 0 }
sub _log_since {
    my ($off) = @_;
    return '' if !-f $LOG;
    open my $fh, '<', $LOG or return '';
    seek $fh, $off, 0; my $c = do { local $/; <$fh> }; close $fh; return $c // '';
}
sub _down_lines {
    my ($log) = @_;
    return grep { /realtime/i && /\bdown\b/i
        && !/\b(?:no longer|not|never)\s+(?:currently\s+|yet\s+|still\s+)?down\b/i }
      split /\n/, $log // '';
}

# HTTP and the t/1236 status parser, verbatim in substance: state
# parsed, negations refused, polarity read, conflict reds.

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
                if ( defined $payload && $payload =~ /d2\.ws\.status/ ) { close $sock; return 1 }
            }
        }
        close $sock if $sock;
        sleep 0.25;
    }
    return 0;
}
sub _stage_producer {
    my ( $port, $id ) = @_;
    my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($port);
    return ( undef, undef ) if !$sock || ( $status // '' ) !~ /101/;
    Local::WebSocketProbe::ws_send_text( $sock, $id );
    my $deadline = time() + 12;
    while ( time() < $deadline ) {
        my ( $op, $frame ) = Local::WebSocketProbe::ws_recv_frame( $sock, $deadline - time() );
        last if !defined $op || $op == 8;
        next if $op != 1;
        my $env = eval { $JSON->decode( $frame // '' ) };
        next if !$env || ref $env ne 'HASH' || ( $env->{identity} // '' ) ne $id;
        if ( ( $env->{payload} // '' ) =~ /\Apid (\d+)\z/ ) {
            push @STAGED, $1 + 0;
            return ( $sock, $1 + 0 );
        }
    }
    return ( $sock, undef );
}
sub _start_serve {
    my ( $http, $ws, $workers ) = @_;
    Local::WebSocketProbe::set_web_config( $config,
        { host => '127.0.0.1', port => $http, websocket_port => $ws } );
    my $r = Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "background path never builds in parent\n" },
        config => $config, files => $files, paths => $paths, runner => $runner );
    push @RUNTIMES, $r;
    my $pid = eval { $r->start_web( host => '127.0.0.1', port => $http, workers => $workers || 1 ) };
    return ( $r, $pid, $@ || '' );
}
sub _serve_gone {
    my ( $pid, $http, $ws ) = @_;
    return $pid && !_alive($pid) && !_accepting($http) && !_listener_owners($ws);
}
sub _direct {
    my (%args) = @_;
    my $port = delete $args{port};
    $port = Local::WebSocketProbe::free_port() if !defined $port;
    Local::WebSocketProbe::set_web_config( $config,
        { host => '127.0.0.1', websocket_port => $port } );
    my $s = Developer::Dashboard::WebSocket->new(
        paths => $paths, setup_seconds => 30, %args );
    push @SERVERS, $s;
    return ( $s, $port );
}
# No listener owner at any sample for the whole window.
sub _never_owned {
    my ( $port, $seconds ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        return 0 if _listener_owners($port);
        sleep 0.15;
    }
    return !_listener_owners($port);
}
sub _skip { Test::More->builder->skip( $_[0] ); return }

my $PARENT = File::Spec->catfile( $SCRATCH, 'parent.pl' );
{
    open my $fh, '>', $PARENT or die $!;
    print {$fh} <<'PERL';
use strict;
use warnings;
$SIG{PIPE} = 'IGNORE';
use Developer::Dashboard::PathRegistry ();
use Developer::Dashboard::WebSocket ();
use Time::HiRes qw(sleep);
my ( $ready, $setup ) = @ARGV;
my $paths  = Developer::Dashboard::PathRegistry->new_from_all_folders;
my $server = Developer::Dashboard::WebSocket->new(
    paths => $paths, idle_seconds => 60, setup_seconds => $setup + 0 );
$server->start;
open my $rf, '>', "$ready.tmp" or die "ready: $!";
print {$rf} "$$\n" . $server->port . "\n";
close $rf;
rename "$ready.tmp", $ready or die "rename: $!";
sleep 1 while 1;
PERL
    close $fh;
}
sub _spawn_parent {
    my ( $ready, $setup ) = @_;
    my @inc = map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC;
    my $log = "$ready.log";
    my $pid = fork();
    die "fork: $!" if !defined $pid;
    if ( $pid == 0 ) {
        open STDIN, '<', '/dev/null';
        open STDOUT, '>>', $log;
        open STDERR, '>>', $log;
        { exec $^X, @inc, $PARENT, $ready, $setup }
        POSIX::_exit(127);
    }
    $CHILDREN{$pid} = 1;
    return $pid;
}
sub _reap_child {
    my ($pid) = @_;
    return if $WINDOWS || $REAPED{$pid};
    my ($done) = _within( 5, sub { waitpid( $pid, WNOHANG ) == $pid } );
    $REAPED{$pid} = 1 if $done;
}

# Recovered real serve handed from subtest 1 to subtest 2.
my %LIVE;

subtest '1 real serve: companion killed mid-serve, loud down inside 10s, no pump' => sub {
    plan tests => 13;
    _clear_seams();
    my $http = Local::WebSocketProbe::free_port();
    my $ws   = Local::WebSocketProbe::free_port();
    my ( $runtime, $pid, $error ) = _start_serve( $http, $ws, 2 );
    ok( $pid, 'premise: real background serve starts' ) or diag $error;
    my ( $code, $json ) = $pid ? _status($http) : ( 0, undef );
    ok( $code == 200 && $json && ( _status_state($json) // '' ) eq 'up' && _serve_check( $ws, 20 ),
        'premise: status explicit up, handshake and first status frame green' );
    my @owners = _listener_owners($ws);
    my $companion = @owners == 1 ? $owners[0] : undef;
    ok( $companion && $companion != $pid && $companion != $$
          && ( $WINDOWS || ( _ppid_of($companion) // -1 ) == $pid ),
        'premise: exactly one listener owner, the serve master own child, not the web or this test' )
      or diag "owners @owners master " . ( $pid // 'none' );
    if ($WINDOWS) {
        _skip('Windows handle census is the Windows seat file; worker control handles judged there, never a pass here');
    }
    else {
        my $control = $companion ? _pipe_ids( $companion, { 0 => 1, 1 => 1 } ) : undef;
        my @workers = grep { $_ != ( $companion // -1 ) } _children_of($pid);
        my @holders;
        for my $w (@workers) {
            my $pipes = _pipe_ids($w);
            push @holders, $w if !$pipes || grep { $control && $control->{$_} } keys %{$pipes || {}};
        }
        ok( $control && keys %$control >= 1 && @workers >= 1 && !@holders,
            'workers forked after start hold no control pipe end (EOF and security; unread census reds)' )
          or diag 'control ' . ( $control ? join( ',', keys %$control ) : 'unread' )
          . " workers @workers holders @holders";
    }
    my $identity = $companion ? _identity($companion) : undef;
    my $offset   = _log_offset();
    my $sent     = 0;
    if ( $companion && ( $WINDOWS || ( _identity($companion) // '' ) eq ( $identity // 'x' ) )
        && join( ',', _listener_owners($ws) ) eq $companion ) {
        $sent = kill 9, $companion;
    }
    my $killed_at = time();
    ok( $sent, 'identity rechecked (owner, parent, start stamp), companion alone killed outright' );
    # The deciding window: log file and census only. No HTTP, no
    # producer_count, nothing that could pump the channel for it.
    my ($loud) = _within( 10, sub { scalar _down_lines( _log_since($offset) ) } );
    my $elapsed = time() - $killed_at;
    ok( $sent && $loud,
        'within 10s, unprompted, the log names realtime down - the serve own tick noticed, not this test' )
      or diag sprintf 'elapsed %.1f log: %s', $elapsed, _log_since($offset);
    ok( $companion && !_alive($companion),
        'companion reaped inside the same bound - no zombie for kill 0 to call up' )
      or diag 'state ' . ( _state($companion) // 'gone' );
    my ( $code2, $json2, $body2 ) = _status($http);
    ok( $code2 == 200 && $json2 && ( _status_state($json2) // '' ) eq 'down',
        'web still usable and /system/status parses down, never stale up' )
      or diag substr( $body2 // '', 0, 400 );
    ok( _never_owned( $ws, 5 ), 'no self-recovery: no listener owner at any sample for 5s' );
    my @down = _down_lines( _log_since($offset) );
    is( scalar @down, 1, 'exactly one realtime-down line for the one death - no cycle, no warn-per-tick' )
      or diag join( ' | ', @down );
    eval { $runtime->stop_web };
    my ($stopped) = _within( 12, sub { _serve_gone( $pid, $http, $ws ) } );
    ok( $stopped, 'degraded serve stops inside the bound, neither port held' );
    my $http2 = Local::WebSocketProbe::free_port();
    my $ws2   = Local::WebSocketProbe::free_port();
    my ( $runtime2, $pid2, $error2 ) = _start_serve( $http2, $ws2, 1 );
    ok( $pid2, 'stop/start: fresh serve starts' ) or diag $error2;
    my @owners2 = _listener_owners($ws2);
    my ( $code3, $json3 ) = $pid2 ? _status($http2) : ( 0, undef );
    ok( $pid2 && _serve_check( $ws2, 20 ) && $code3 == 200 && $json3
          && ( _status_state($json3) // '' ) eq 'up'
          && @owners2 == 1 && $owners2[0] != ( $companion // -1 ),
        'stop/start alone recovers: serving, explicit up, one fresh companion' );
    %LIVE = ( runtime => $runtime2, pid => $pid2, http => $http2, ws => $ws2,
        companion => @owners2 == 1 ? $owners2[0] : undef );
};

subtest '2 supervision gone: force-exit in a real serve tears down, loud, no cycles' => sub {
    plan tests => 13;
    my ( $pid, $http, $ws, $companion ) = @LIVE{qw(pid http ws companion)};
    ok( $pid && $companion && _alive($companion), 'premise: recovered serve standing with its companion' );
    # Per-client containment stays: one bad client is not loop death.
    if ($ws) {
        my ( $sock, $status ) = Local::WebSocketProbe::ws_handshake($ws);
        if ( $sock && ( $status // '' ) =~ /101/ ) {
            Local::WebSocketProbe::ws_send_frame( $sock, opcode => 1, masked => 0, payload => 'unmasked' );
            print {$sock} "\x81\xffgarbage";
            close $sock;
        }
        sleep 1;
    }
    ok( $companion && join( ',', _listener_owners($ws) ) eq $companion && _serve_check( $ws, 10 ),
        'per-client containment: a bad client frame does not kill or replace the companion' );
    my ( $psock, $producer ) = $ws ? _stage_producer( $ws, 'ws:cmd:force595:wsfixture.stubborn' ) : ();
    ok( $producer && _alive($producer), 'premise: TERM-ignoring producer stands, named by its own pid line' );
    if ($WINDOWS) {
        _skip('Windows handle census is the Windows seat file, never a pass here');
    }
    else {
        my $control = $companion ? _pipe_ids( $companion, { 0 => 1, 1 => 1 } ) : undef;
        my $pipes   = $producer  ? _pipe_ids($producer) : undef;
        ok( $control && $pipes && !( grep { $control->{$_} } keys %$pipes ),
            'producer holds no control pipe end' );
    }
    my $offset = _log_offset();
    _plant('ws-force-exit');
    my ($exited) = _within( 10, sub { $companion && !_alive($companion) } );
    ok( $exited, 'loop exit inside 10s: companion itself exits and is reaped, no supervised restart in-process' )
      or diag 'owners ' . join( ',', _listener_owners($ws) ) . ' state ' . ( _state($companion) // 'gone' );
    my ($loud) = _within( 3, sub { scalar _down_lines( _log_since($offset) ) } );
    ok( $loud, 'loud: log names realtime down with the loop ending, unprompted by HTTP or producer_count' )
      or diag _log_since($offset);
    my ($prod_gone) = _within( 5, sub { $producer && _gone($producer) } );
    ok( $prod_gone, 'producers torn down, not records discarded over a standing family' );
    ok( _never_owned( $ws, 6 ), 'no restart cycles: no listener owner at any sample for 6s while the seam stands' );
    my @down = _down_lines( _log_since($offset) );
    is( scalar @down, 1, 'exactly one realtime-down line - an empty-registry cycle would warn or serve again' )
      or diag join( ' | ', @down );
    my ( $code, $json ) = _status($http);
    ok( $code == 200 && $json && ( _status_state($json) // '' ) eq 'down',
        'status down while the web stays usable' );
    close $psock if $psock;
    _clear_seams();
    eval { $LIVE{runtime}->stop_web } if $LIVE{runtime};
    my ($stopped) = _within( 12, sub { _serve_gone( $pid, $http, $ws ) } );
    ok( $stopped, 'stop inside the bound after loop death' );
    my $http2 = Local::WebSocketProbe::free_port();
    my $ws2   = Local::WebSocketProbe::free_port();
    my ( $runtime2, $pid2, $error2 ) = _start_serve( $http2, $ws2, 1 );
    ok( $pid2 && _serve_check( $ws2, 20 ), 'recovery is stop/start only, and it works' ) or diag $error2;
    eval { $runtime2->stop_web } if $pid2;
    my ($stopped2) = _within( 12, sub { _serve_gone( $pid2, $http2, $ws2 ) } );
    ok( $stopped2, 'final real serve stopped, nothing held' );
    %LIVE = ();
};

subtest '3 loop throw: teardown, loud, exit, verdict repeated' => sub {
    plan tests => 9;
    _clear_seams();
    my ( $server, $port ) = _direct();
    my ($started) = _bounded( 40, sub { $server->start } );
    my @owners = _listener_owners($port);
    my $companion = @owners == 1 ? $owners[0] : undef;
    ok( $started && $companion && $companion != $$, 'premise: companion serving as the one owner' );
    my ( $psock, $producer ) = _stage_producer( $port, 'ws:cmd:throw595:wsfixture.stubborn' );
    ok( $producer && _alive($producer), 'premise: TERM-ignoring producer stands' );
    my $offset = _log_offset();
    _plant('ws-loop-throw');
    my ($seen) = _within( 10, sub { defined _marker('ws-loop-throw.seen') } );
    ok( $seen, 'seam premise: ws-loop-throw.seen - missing seam is a Felix test-seam fault, not a skip' );
    my ($exited) = _within( 10, sub { $companion && !_alive($companion) } );
    ok( $seen && $exited, 'loop throw: companion exits inside 10s, no fresh state served over the old family' );
    my ($prod_gone) = _within( 5, sub { $producer && _gone($producer) } );
    ok( $seen && $prod_gone, 'loop throw tears the producers down before exit' );
    ok( $seen && _log_since($offset) =~ /loop|realtime.*down|down.*realtime/is,
        'loud: the loop failure or realtime down stands in the log' ) or diag _log_since($offset);
    ok( $seen && _never_owned( $port, 5 ), 'no automatic restart after a throw' );
    close $psock if $psock;
    _clear_seams();
    my ( $ok1, undef, $err1, $t1 ) = _bounded( 15, sub { $server->stop } );
    ok( $seen && !$ok1 && $err1 =~ /loop|down|not proven|did not stop/i && $t1 <= 10,
        'stop after loop death is a loud failure inside 10s, never success by silence' )
      or diag "ok=$ok1 err=$err1 t=$t1";
    my ( $ok2, undef, $err2 ) = _bounded( 15, sub { $server->stop } );
    ok( $seen && !$ok2 && $err2 eq $err1, 'second stop repeats the retained verdict whole' )
      or diag "first=$err1 second=$err2";
};

subtest '4 stop without exit: ignore-stop, escalation loud, port 0 never two' => sub {
    plan tests => 10;
    _clear_seams();
    _plant('ws-ignore-stop');
    my ( $server, undef ) = _direct( port => 0 );
    my ($started) = _bounded( 40, sub { $server->start } );
    my $port = $server->port;
    my @owners = _listener_owners($port);
    my $companion = @owners == 1 ? $owners[0] : undef;
    ok( $started && $port && $companion, 'premise: port 0 companion on its real reported port, one owner' );
    my ( $psock, $producer ) = $port ? _stage_producer( $port, 'ws:cmd:ignore595:wsfixture.stubborn' ) : ();
    ok( $producer && _alive($producer), 'premise: stubborn producer stands' );
    ok( defined _marker('ws-ignore-stop.active'),
        'seam premise: ws-ignore-stop.active - missing seam is a Felix test-seam fault' );
    my ( $ok, undef, $err, $elapsed ) = _bounded( 20, sub { $server->stop } );
    my $seen = defined _marker('ws-ignore-stop.seen') ? 1 : 0;
    cmp_ok( $elapsed, '<=', 10, 'stop total inside 10s, escalation included, never 15.5s' );
    ok( $seen && !$ok && $err =~ /not proven|escalation|did not|down/i,
        'a companion that would not exit on its stop frame is a loud failure, never success' )
      or diag "seen=$seen ok=$ok err=$err";
    ok( $companion && !_alive($companion), 'when stop answers the companion is proven gone and reaped, no zombie' );
    my ($prod_gone) = _within( 5, sub { $producer && _gone($producer) } );
    ok( $seen && $prod_gone, 'escalation orphans no stubborn producer (group or job containment, token rechecked)' );
    my ( $ok2, undef, $err2 ) = _bounded( 15, sub { $server->stop } );
    ok( $seen && !$ok2 && $err2 eq $err, 'record kept: second stop repeats the verdict, no early-return up' )
      or diag "first=$err second=$err2";
    close $psock if $psock;
    _clear_seams();
    my ($restarted) = _bounded( 40, sub { $server->start } );
    my $port2 = $server->port;
    my @owners2 = _listener_owners($port2);
    ok( $restarted && $port2 && @owners2 == 1 && $owners2[0] != ( $companion // -1 )
          && $companion && !_alive($companion) && ( $port2 == $port || !_listener_owners($port) ),
        'port 0 restart yields exactly one fresh companion, never a silent second beside the old' )
      or diag "port2 " . ( $port2 // 'none' ) . " owners @owners2";
    my ( $clean, undef, $cerr, $ct ) = _bounded( 15, sub { $server->stop } );
    ok( $clean && $ct <= 10 && @owners2 == 1 && !_alive( $owners2[0] ),
        'clean twin: success only over a proven reaped exit inside 10s' ) or diag $cerr;
};

subtest '5 stopped frame over a standing companion is not success' => sub {
    plan tests => 8;
    _clear_seams();
    _plant('ws-stopped-standing');
    my ( $server, $port ) = _direct();
    my ($started) = _bounded( 40, sub { $server->start } );
    my @owners = _listener_owners($port);
    my $companion = @owners == 1 ? $owners[0] : undef;
    ok( $started && $companion, 'premise: companion serving' );
    my ( $psock, $producer ) = _stage_producer( $port, 'ws:cmd:standing595:wsfixture.stubborn' );
    ok( $producer && _alive($producer), 'premise: stubborn producer stands' );
    my ( $ok, undef, $err, $elapsed ) = _bounded( 20, sub { $server->stop } );
    my $seen = defined _marker('ws-stopped-standing.seen') ? 1 : 0;
    cmp_ok( $elapsed, '<=', 10, 'stop inside 10s whole' );
    ok( $seen && !$ok && $err =~ /not proven|escalation|standing|did not|down/i,
        'stopped frame plus standing process dies loud - the pid is never discarded as success (seam owed if unseen)' )
      or diag "seen=$seen ok=$ok err=$err";
    ok( $companion && !_alive($companion), 'companion proven gone and reaped when stop answers' );
    my ($prod_gone) = _within( 5, sub { $producer && _gone($producer) } );
    ok( $seen && $prod_gone, 'producer not orphaned by the escalation' );
    my ( $ok2, undef, $err2 ) = _bounded( 15, sub { $server->stop } );
    ok( $seen && !$ok2 && $err2 eq $err, 'second stop repeats the retained verdict' );
    close $psock if $psock;
    _clear_seams();
    my ($released) = _within( 10, sub { !_listener_owners($port) && _bindable($port) } );
    ok( $released, 'port released, census and bind together' );
};

subtest '6 ready plus EOF: start never reports up for a dead companion' => sub {
    plan tests => 8;
    _clear_seams();
    _plant('ws-exit-after-ready');
    my ( $server, $port ) = _direct();
    my ( $ok, undef, $err, $elapsed ) = _bounded( 45, sub { $server->start } );
    my $done = _marker('ws-exit-after-ready.done');
    my ( $cpid, $cport ) = defined $done && $done =~ /(\d+)\s+(\d+)/ ? ( $1 + 0, $2 + 0 ) : ();
    ok( $cpid && $cport == $port,
        'seam premise: ready provably sent for this port before the exit (Felix seam owed if absent)' )
      or diag 'marker ' . ( $done // 'none' );
    ok( $cpid && !$ok, 'start fails: EOF or exit after ready is honoured, never up-forever' )
      or diag "ok=$ok err=$err";
    ok( $cpid && $err =~ /exited|down|closed|eof|fault/i, 'failure loud, naming the dead companion' )
      or diag $err;
    cmp_ok( $elapsed, '<=', 25, 'bounded: no 60 second hello wait hiding the race' );
    ok( $cpid && !_alive($cpid), 'dead companion reaped, no zombie held' );
    ok( !_listener_owners($port), 'no listener stands after the failed start' );
    _clear_seams();
    eval { $server->stop } if $ok;
    my ($again) = _bounded( 40, sub { $server->start } );
    ok( $again && _serve_check( $port, 15 ), 'same object recovers clean without the seam' );
    my ( $clean, undef, $cerr ) = _bounded( 15, sub { $server->stop } );
    ok( $clean && !_listener_owners($port), 'clean stop' ) or diag $cerr;
};

subtest '7 setup_seconds includes the hello' => sub {
    plan tests => 6;
    _clear_seams();
    _plant( 'ws-hello-block', "40\n" );
    my ( $server, $port ) = _direct( setup_seconds => 10 );
    my @before = $WINDOWS ? () : _children_of($$);
    my ( $ok, undef, $err, $elapsed ) = _bounded( 30, sub { $server->start } );
    my $active = defined _marker('ws-hello-block.active') ? 1 : 0;
    ok( $active, 'seam premise: ws-hello-block.active (Felix seam owed if absent)' );
    ok( $active && !$ok, 'a hello blocked past setup_seconds fails the start' ) or diag "ok=$ok err=$err";
    ok( $active && $elapsed <= 18,
        'inside setup_seconds plus teardown grace, never setup plus 60' )
      or diag "elapsed $elapsed";
    ok( $active && $err =~ /setup|hello/i && $err =~ /10|seconds/i,
        'loud, naming the setup or hello bound' ) or diag $err;
    my %before = map { $_ => 1 } @before;
    my @left = $WINDOWS ? () : grep { !$before{$_} && _alive($_) } _children_of($$);
    ok( $active && !_listener_owners($port) && !@left, 'blocked companion ended and reaped, nothing held' )
      or diag "left @left";
    kill 9, @left if @left && !$ok;
    _clear_seams();
    eval { $server->stop } if $ok;
    my ($again) = _bounded( 40, sub { $server->start } );
    my $serves = $again && _serve_check( $port, 15 );
    my ($clean) = _bounded( 15, sub { $server->stop } );
    ok( $serves && $clean, 'recovery without the seam serves and stops clean' );
};

subtest '8 parent death: setup-blocked and loop-sleeping companions die inside 10s' => sub {
    plan tests => 8;
    if ($WINDOWS) {
        _skip('Windows job-object wedged parent kill is the Windows seat file, never a pass here') for 1 .. 8;
        return;
    }
    _clear_seams();
    _plant( 'ws-setup-block', "40\n" );
    my $port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { host => '127.0.0.1', websocket_port => $port } );
    my $ready  = File::Spec->catfile( $SCRATCH, 'setup-parent.ready' );
    my $parent = _spawn_parent( $ready, 60 );
    my $companion;
    my ($found) = _within( 20, sub { my @k = _children_of($parent); $companion = $k[0] if @k == 1; return $companion } );
    ok( $found && $companion, 'premise: setup-blocked companion found as the staged parent own child' );
    sleep 2;
    ok( $companion && _alive($companion) && !_listener_owners($port) && !-f $ready,
        'premise: still blocked in setup, no listener, parent still in start' );
    my $identity = _identity($parent);
    my $sent = $identity && ( _identity($parent) // '' ) eq $identity ? kill( 9, $parent ) : 0;
    _reap_child($parent);
    ok( $sent, 'identity rechecked, parent alone killed outright' );
    my ($died) = _within( 10, sub { $companion && _gone($companion) } );
    ok( $sent && $died,
        'setup-blocked companion gone inside 10s - the EOF check runs during the sleep, not after 40s' )
      or diag 'state ' . ( _state($companion) // 'gone' );
    kill 9, $companion if $companion && _alive($companion);
    _clear_seams();

    my $port2 = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config, { host => '127.0.0.1', websocket_port => $port2 } );
    my $ready2  = File::Spec->catfile( $SCRATCH, 'loop-parent.ready' );
    my $parent2 = _spawn_parent( $ready2, 30 );
    my ($up) = _within( 30, sub { -f $ready2 } );
    my @owners = _listener_owners($port2);
    my $companion2 = @owners == 1 ? $owners[0] : undef;
    ok( $up && $companion2 && ( _ppid_of($companion2) // -1 ) == $parent2 && _serve_check( $port2, 10 ),
        'premise: staged parent serving through its own companion' );
    _plant( 'ws-loop-block', "40\n" );
    my ($active) = _within( 10, sub { defined _marker('ws-loop-block.active') } );
    ok( $active, 'seam premise: ws-loop-block.active, companion sleeping in its loop (Felix seam owed if absent)' );
    my $identity2 = _identity($parent2);
    my $sent2 = $identity2 && ( _identity($parent2) // '' ) eq $identity2 ? kill( 9, $parent2 ) : 0;
    _reap_child($parent2);
    ok( $sent2, 'identity rechecked, parent alone killed outright' );
    my ($died2) = _within( 10, sub { $companion2 && _gone($companion2) && !_listener_owners($port2) } );
    ok( $active && $sent2 && $died2 && _bindable($port2),
        'sleeping companion gone inside 10s and port bindable (SIGSTOP alone is the documented exception)' )
      or diag 'state ' . ( _state($companion2) // 'gone' );
    kill 9, $companion2 if $companion2 && _alive($companion2);
    _clear_seams();
};

subtest '9 frozen whole generation: web settings and every timing scalar' => sub {
    plan tests => 9;
    _clear_seams();
    my ( $server, $port ) = _direct(
        handshake_seconds => 1, idle_seconds => 2, liveness_seconds => 9 );
    my ($started) = _bounded( 40, sub { $server->start } );
    ok( $started && _serve_check( $port, 15 ), 'premise: generation serving on non-default scalars' );
    my $edited = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '127.0.0.1', websocket_port => $edited, workers => 4 } );
    is( $config->web_settings->{websocket_port}, $edited,
        'premise: config on disk really edited mid-serve' );
    ok( _listener_owners($port) && !_listener_owners($edited) && _serve_check( $port, 10 ),
        'generation does not move: snapshot port serves, edited port unheld' );
    # Clocks in parallel: a silent open client (liveness), a silent
    # TCP connection (handshake), a producer left idle (idle).
    my ( $live_sock, $live_status ) = Local::WebSocketProbe::ws_handshake($port);
    my $live_at = time();
    my $raw = IO::Socket::INET->new( PeerAddr => '127.0.0.1', PeerPort => $port,
        Proto => 'tcp', Timeout => 3 );
    my $handshake_closed = $raw && Local::WebSocketProbe::ws_socket_closed( $raw, 8 );
    ok( $handshake_closed, 'handshake_seconds 1 frozen: silent connection closed inside 8s, not the 30 default' );
    my ( $psock, $producer ) = _stage_producer( $port, 'ws:cmd:frozen595:wsfixture.lines' );
    close $psock if $psock;
    my ($idle_gone) = _within( 12, sub { $producer && _gone($producer) } );
    ok( $producer && $idle_gone, 'idle_seconds 2 frozen: unsubscribed producer reaped, not the 30 default' );
    my $remain = 20 - ( time() - $live_at );
    my $live_closed = $live_sock && ( $live_status // '' ) =~ /101/
      && Local::WebSocketProbe::ws_socket_closed( $live_sock, $remain > 1 ? $remain : 1 );
    ok( $live_closed && time() - $live_at < 25,
        'liveness_seconds 9 frozen: silent open client evicted well inside the 45 default' );
    my ( $clean, undef, $cerr ) = _bounded( 15, sub { $server->stop } );
    ok( $clean, 'frozen generation stops clean' ) or diag $cerr;
    my ($again) = _bounded( 40, sub { $server->start } );
    ok( $again && $server->port == $edited && _serve_check( $edited, 15 ),
        'only the next generation picks the edited config up, whole' );
    my ($clean2) = _bounded( 15, sub { $server->stop } );
    ok( $clean2 && !_listener_owners($edited), 'clean stop, nothing held' );
};

subtest '10 STDOUT off the control channel' => sub {
    plan tests => 6;
    _clear_seams();
    _plant('ws-stray-stdout');
    my ( $server, $port ) = _direct();
    my ($started) = _bounded( 40, sub { $server->start } );
    ok( $started, 'premise: companion starts with the stray-STDOUT seam standing' );
    my ($done) = _within( 10, sub { defined _marker('ws-stray-stdout.done') } );
    ok( $done, 'seam premise: stray line provably printed to STDOUT by name (Felix seam owed if absent)' );
    ok( $done && _serve_check( $port, 15 ),
        'channel lives: handshake and status frame after the stray print' );
    my ( $psock, $producer ) = _stage_producer( $port, 'ws:cmd:stdout595:wsfixture.lines' );
    my ( $counted, $count ) = _bounded( 10, sub { $server->producer_count('ws:cmd:stdout595:wsfixture.lines') } );
    ok( $done && $producer && $counted && ( $count // -1 ) == 1,
        'frames uncorrupted both ways: registry request answered whole after the stray print' )
      or diag 'count ' . ( $count // 'none' );
    close $psock if $psock;
    my @owners = _listener_owners($port);
    _clear_seams();
    my ( $clean, undef, $cerr, $elapsed ) = _bounded( 15, sub { $server->stop } );
    ok( $done && $clean && $elapsed <= 10, 'stop verdict frame also uncorrupted, clean inside 10s' )
      or diag $cerr;
    ok( @owners == 1 && !_alive( $owners[0] ) && !_listener_owners($port),
        'companion reaped, port released' );
};

__END__

=pod

=head1 NAME

t/1241-issue595-lifecycle-loud-down.t - issue 595 Phase 1 lifecycle: mid-serve death loud unprompted, stop only on proven exit, supervision gone, 10 second bounds

=head1 PURPOSE

Pins the lifecycle faults from the hostile read of the first 595
implementation, as adjudicated: a companion killed inside a real
standing serve is noticed by the serve itself inside 10 seconds,
with no test-side pump and no HTTP request during the bound,
realtime named down once in the log and in /system/status, the
zombie reaped, the web usable, and recovery by stop/start only; a
loop exit or throw tears producers down, is loud, ends the
companion and never cycles, while one bad client stays contained;
stop success stands only over a proven reaped exit, escalation
and a stopped frame over a standing process are loud failures
with the verdict retained and producers never orphaned, and port
0 never yields two companions; a crash just after ready fails the
start; setup_seconds includes the hello; setup-blocked and
loop-sleeping companions die inside 10 seconds of parent death;
web workers and producers hold no control descriptor; the whole
generation config, timing scalars included, is frozen; and a
stray STDOUT print cannot corrupt the control channel.

=head1 WHY IT EXISTS

The first implementation greened its pins because the tests pumped
the control channel: in a standing serve nobody did, so a crashed
companion stood as a zombie that kill 0 called up, with no log
line, for the whole serve. Beside it, stop could discard a
standing pid as success, ready plus EOF reported up forever, and
an internal supervisor restarted the loop over discarded producer
records. These cells stage each shape for real - a background
serve, an outright kill, a stubborn producer, a blocked setup -
and judge the operating system census, the log and the wire, so a
fix that only works when a test asks cannot pass.

=head1 WHEN TO USE

Run it when companion spawn, the serve tick, stop and escalation,
setup bounds, the serving loop, descriptor inheritance, the hello
snapshot or the status record changes, and on the threadless Mac
leg, which judges it with no thread guard. Windows handle census
and job-object cells skip by name here and are judged in the
Windows seat file; a skip is never a pass.

=head1 HOW TO USE

  prove -Ilib -Iblib/lib -Iblib/arch -lv t/1241-issue595-lifecycle-loud-down.t

One fixture home, real background serves and direct companions on
free loopback ports, every wait bounded. Seams are files in the
sessions root; the contract for each seam owed by the
implementation, with its marker file, stands in the header, and a
missing seam reds its premise rather than skipping. SIGSTOP is
the one documented exception: a suspended process can run no
code, so it is not pinned as a 10 second death. Identity is
rechecked before any signal, and only this file own processes are
signalled. Cleanup runs on every path.

=head1 WHAT USES IT

The issue 595 workflow: Maya pins, a cross-pair tester attacks the
pins, Felix implements without changing tests, Maya hostile-reads,
and the proofs run it on every leg with the threadless Mac
deciding. Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

Kill the companion of a standing serve and touch nothing: inside
10 seconds the log carries one realtime-down line, the pid is gone
entirely rather than a zombie, /system/status then parses down
over a usable web, and no listener reappears until stop/start. A
companion that sends a stopped frame and keeps standing makes
stop die loud with its producers contained, and the second stop
repeats the same verdict.

=head1 EXPECTED STATE

At the Phase 3 implementation all cells pass, threaded and
threadless, with the named Windows skips judged in the Windows
file. At cf4e6cabb54d the mid-serve, supervision, seam and bound
cells red for the reasons in the header red record. Mac and
Windows are unrun at this head.

=cut
