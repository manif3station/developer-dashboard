use strict;
use warnings;

# Issue 618. First stacked on 479 head 81e50c30 as prep; the
# implementation now stands under these pins, so they judge
# the built roads, not a prep shape. Availability only;
# the 479 proven-identity ruling stands in
# full and nothing here may widen a sweep or signal an unproven
# pid to save time.
#
# Pinned seam, for Ryan's ruling before implementation: one
# shared bounded external-command road in ProcessSupervision.
# $STOP_DEADLINE, when set, is the ONE absolute wall-clock
# deadline (Time::HiRes time) every stop command and scan is
# charged to. The driver sets only it, never RuntimeManager's
# old $_SIGNAL_DEADLINE, so a road reading a second deadline
# reds. $EXTERNAL_COMMAND_SECONDS is the
# production per-command bound when no deadline stands. Without
# a scaled seam a hung-command pin can only wait out production
# minutes or guess the constant, so the seam is named here
# rather than discovered. These pins judge that commands
# and scans obey whatever shared deadline the stop sets and
# that the production per-command default is small. Ryan's
# ruling stands and is built: 180 seconds, RuntimeManager,
# shared, so
# $Developer::Dashboard::RuntimeManager::STOP_CEILING_SECONDS
# is 180, stop_all sets one deadline both phases inherit, and
# nested bursts never reset it. The direct entries carry the
# same ceiling (Iris re-attack): stop_web and stop_collectors
# called alone - the CLI stop/restart roads - set one 180
# second deadline when none stands, inherit a standing one
# exact and leave it standing, and clear only their own, on
# a die as on a return, so no spent deadline leaks into later
# commands. Coverage is dead globally per
# 18 Dec 2026, not held.
#
# Every hung cell runs in a child driver under a hard parent
# timeout, so a product hang reds a cell and never hangs a leg.
# The fake taskkill/PowerShell hangs 20 seconds; a bounded road
# answers inside its 2 second deadline plus grace. A batch
# fake on Windows decides the bound and teardown roads, never
# the real taskkill/PowerShell shape (Ruth attack, slice B at
# the end judges that shape with the real System32 commands
# on MSWin32, and the exact gated argv on POSIX); POSIX runs
# the same cells with is_windows simulated and a shell fake,
# which judges the bound but not Windows process teardown.
# Named Windows bound (Iris attack): a bare system('taskkill')
# may never run a .bat fake through CreateProcess, so the
# invoked premises red loudly there until every leaf routes
# through its command seam; that red is evidence, not a skip.

use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use IPC::Open3 qw(open3);
use POSIX qw(WNOHANG);
use Symbol qw(gensym);
use Time::HiRes qw(time sleep);
use lib 'lib';

my $tmp = tempdir( CLEANUP => 1 );
my $win = $^O eq 'MSWin32';
my $fakebin = File::Spec->catdir( $tmp, 'bin' );
mkdir $fakebin or die $!;
my $fake = File::Spec->catfile( $fakebin, $win ? 'taskkill.bat' : 'taskkill' );
my $log  = File::Spec->catfile( $tmp, 'invoked.log' );

sub _write {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "$path: $!";
    print {$fh} $text;
    close $fh or die $!;
}

if ($win) {
    # The .bat is a launcher only (Jenkins 1291 audit): batch
    # has no own pid to log, so every qr/PID=/ premise and the
    # abandoned-child cell red on staging alone, and its echo
    # shapes had already drifted from the shell fake (ss
    # listener without users:(...), Cant exec without the
    # quotes the product shape carries, %* and emit values at
    # the mercy of cmd). One Perl fake behind the .bat, the
    # t/1015 shape, answers the identical bytes, exit codes
    # and PID=$$ log as the shell fake for every mode that
    # runs unskipped on Windows; the argv-discriminating
    # tree/win/stateful modes stay skipped by name below, as
    # a PowerShell script through cmd is still not argv this
    # staging can judge. Named shape, not hidden: this is
    # cmd plus one child, where taskkill.exe is one exe and
    # PowerShell may spawn its own - so a bounded road that
    # ends only the root it spawned still leaks the child
    # here, and the abandoned-child cell names that leak
    # rather than the staging pretending it away. No single
    # path seam can stage a truer exe: a copied perl.exe
    # parses /PID as its script and -eo as its own switches.
    _write( File::Spec->catfile( $fakebin, 'fake618.pl' ), <<'FAKEPL' );
use strict;
use warnings;
binmode STDOUT;
binmode STDERR;
my $name = shift @ARGV;
$name = '' if !defined $name;
if ( my $path = $ENV{FAKE618_LOG} ) {
    if ( open my $fh, '>>', $path ) {
        binmode $fh;
        print {$fh} "PID=$$ @ARGV\n";
        close $fh;
    }
}
my $mode = $ENV{FAKE618_MODE} || '';
if ( $mode eq 'hang' ) { sleep 20; exit 0 }
if ( $mode eq 'nethang' ) { sleep 20; exit 0 }
if ( $mode eq 'netempty' ) {
    print $name eq 'netstat'
      ? "TCP 127.0.0.1:61987 0.0.0.0:0 LISTENING 618001\n"
      : "618002\n";
    exit 0;
}
if ( $mode eq 'slow' ) { sleep 1;  exit 0 }
if ( $mode eq 'slow15' ) { select undef, undef, undef, 1.5; exit 0 }
if ( $mode eq 'fail' ) { print STDERR "ERROR: access denied\n"; exit 1 }
if ( $mode eq 'rows' ) { print "618001\t1\t123456\n"; exit 0 }
if ( $mode eq 'listener' ) {
    print qq{LISTEN 0 5 127.0.0.1:61987 users:(("x618",pid=618001,fd=3))\n};
    exit 0;
}
if ( $mode eq 'pids' ) { print "618001\n"; exit 0 }
if ( $mode eq 'emit' ) { print( ( $ENV{FAKE618_EMIT} // '' ), "\n" ); exit 0 }
if ( $mode eq 'nomatch' ) { exit 1 }
if ( $mode eq 'psgone' ) {
    print STDERR "ps: 444444: No such process\n"; exit 1;
}
if ( $mode eq 'psgone2' ) {
    print STDERR "ps: 444444: pid too large\n"; exit 1;
}
if ( $mode eq 'pseperm' ) {
    print STDERR "ps: Operation not permitted\n"; exit 1;
}
if ( $mode eq 'pskernel' ) {
    print STDERR "ps: could not read kernel table\n"; exit 1;
}
if ( $mode eq 'netlink' && $name eq 'ss' ) {
    print STDERR "Cannot open netlink socket: No such file or directory\n";
    exit 255;
}
if ( $mode eq 'ssgone' && $name eq 'ss' ) {
    print STDERR qq{Can't exec "ss": No such file or directory\n};
    exit 127;
}
if ( $mode eq 'lsofgone' && $name eq 'lsof' ) {
    print STDERR qq{Can't exec "lsof": No such file or directory\n};
    exit 127;
}
exit 127 if $mode eq 'lsof127' && $name eq 'lsof';
exit 127 if $mode eq 'net127'  && $name eq 'netstat';
if ( $mode eq 'lsofholder1' ) { print "p618001\n"; exit 1 }
if ( $mode eq 'sspidless' && $name eq 'ss' ) {
    print "LISTEN 0 5 127.0.0.1:61987 0.0.0.0:*\n"; exit 0;
}
if ( $mode eq 'recycled' ) { print "618001\t1\t999999\n"; exit 0 }
if ( $mode eq 'notoken' )  { print "618001\t1\t\n";     exit 0 }
exit 1 if $mode eq 'netnomatch' && $name eq 'netstat';
if ( $mode eq 'neterr' && $name eq 'netstat' ) {
    print STDERR "netstat: access denied\n"; exit 1;
}
exit 0;
FAKEPL
    my $perl = File::Spec->rel2abs($^X);
    _write( $fake, join "\r\n",
        '@echo off',
        qq{"$perl" "%~dp0fake618.pl" %~n0 %*},
        '@exit /b %ERRORLEVEL%', '' );
}
else {
    _write( $fake, <<'SH' );
#!/bin/sh
echo "PID=$$ $@" >> "$FAKE618_LOG"
case "$FAKE618_MODE" in
  hang) exec sleep 20 ;;
  groupterm)
    (trap '' TERM; exec sleep 20) & child=$!
    echo "PID=$child ignored-term-child" >> "$FAKE618_LOG"
    trap 'exit 0' TERM
    wait "$child" ;;
  nethang) for q in /bin/sleep /usr/bin/sleep; do
      if [ -x "$q" ]; then exec "$q" 20; fi; done; exit 127 ;;
  netempty) case "${0##*/}" in
      netstat) printf 'TCP 127.0.0.1:61987 0.0.0.0:0 LISTENING 618001\n' ;;
      *) printf '618002\n' ;;
    esac ;;
  slow) sleep 1 ;;
  slow15) sleep 1.5 ;;
  fail) echo "ERROR: access denied" >&2; exit 1 ;;
  rows) printf '618001\t1\t123456\n' ;;
  listener) printf 'LISTEN 0 5 127.0.0.1:61987 users:(("x618",pid=618001,fd=3))\n' ;;
  pids) printf '618001\n' ;;
  emit) printf '%s\n' "$FAKE618_EMIT" ;;
  sigdie) printf 'partial618\n'; kill -TERM $$ ;;
  nomatch) exit 1 ;;
  psgone) echo "ps: 444444: No such process" >&2; exit 1 ;;
  psgone2) echo "ps: 444444: pid too large" >&2; exit 1 ;;
  pseperm) echo "ps: Operation not permitted" >&2; exit 1 ;;
  pskernel) echo "ps: could not read kernel table" >&2; exit 1 ;;
  realgateexact|realgaterecycled)
    # Ruth slice B: one fake behind both seams. A /PID call
    # is taskkill (TERM has no /F; in the recycled shape the
    # worker ends on it and a stranger, ticks 999999, holds
    # the pid from then on; a /F call fells the holder). CIM
    # answers the same truth the state file holds.
    st=""; if [ -n "$FAKE618_STATE" ] && [ -f "$FAKE618_STATE" ]; then st=$(cat "$FAKE618_STATE"); fi
    case "$*" in
      *"/PID"*)
        case "$*" in
          *"/F"*) printf 'dead' > "$FAKE618_STATE" ;;
          *) if [ "$FAKE618_MODE" = realgaterecycled ]; then printf 'stranger' > "$FAKE618_STATE"; fi ;;
        esac ;;
      *)
        h=123456; if [ "$st" = stranger ]; then h=999999; fi; if [ "$st" = dead ]; then h=""; fi
        case "$*" in
          *"-Filter"*) if [ -n "$h" ]; then printf '618001\t1\t%s\n' "$h"; fi ;;
          *Win32_Process*)
            if [ -n "$h" ]; then printf '618001\t1\t%s\n' "$h"; fi
            printf '618003\t1\t50000\n' ;;
        esac ;;
    esac ;;
  netlink) case "${0##*/}" in ss) echo "Cannot open netlink socket: No such file or directory" >&2; exit 255 ;; esac ;;
  ssgone) case "${0##*/}" in ss) echo "Can't exec \"ss\": No such file or directory" >&2; exit 127 ;; esac ;;
  lsofgone) case "${0##*/}" in lsof) echo "Can't exec \"lsof\": No such file or directory" >&2; exit 127 ;; esac ;;
  lsof127) case "${0##*/}" in lsof) exit 127 ;; esac ;;
  net127) case "${0##*/}" in netstat) exit 127 ;; esac ;;
  lsofholder1) printf 'p618001\n'; exit 1 ;;
  realps) case "${0##*/}" in ps) for q in /bin/ps /usr/bin/ps; do
      if [ -x "$q" ]; then exec "$q" "$@"; fi; done ;; esac ;;
  recycledchild|recycledstrangerchild)
    c=200000; if [ "$FAKE618_MODE" = recycledstrangerchild ]; then c=1000000; fi
    case "$*" in
      *"ParentProcessId ="*|*"ParentProcessId="*|*"ProcessId = 618002"*|*"ProcessId=618002"*)
        printf '618002\t618001\t%s\n' "$c" ;;
      *"-Filter"*) printf '618001\t1\t999999\n' ;;
      *Win32_Process*) printf '618001\t1\t999999\n618002\t618001\t%s\n' "$c" ;;
    esac ;;
  sspidless) case "${0##*/}" in ss) printf 'LISTEN 0 5 127.0.0.1:61987 0.0.0.0:*\n' ;; esac ;;
  sspidlessclosing) case "${0##*/}" in ss)
    if [ ! -f "$FAKE618_STATE" ]; then
      printf 'closed' > "$FAKE618_STATE"
      printf 'LISTEN 0 5 127.0.0.1:61987 0.0.0.0:*\n'
    fi ;; esac ;;
  windeadchild|windeadnochild|winoldstranger|wingracechild|wingracerecycled|winslowkill|winslowkillnochild|winemptycim|wingracenochild)
    st=""; if [ -n "$FAKE618_STATE" ] && [ -f "$FAKE618_STATE" ]; then st=$(cat "$FAKE618_STATE"); fi
    h=""; c=1
    case "$FAKE618_MODE" in
      windeadchild) ;;
      windeadnochild) c="" ;;
      winoldstranger) h=100000 ;;
      wingracechild|winslowkill|winemptycim) if [ "$st" != dead ]; then h=123456; fi ;;
      winslowkillnochild|wingracenochild) c=""; if [ "$st" != dead ]; then h=123456; fi ;;
      wingracerecycled) case "$st" in stranger) h=999999 ;; gone) ;; *) h=123456 ;; esac ;;
    esac
    if [ -n "$FAKE618_STATE" ] && [ -f "$FAKE618_STATE.childgone" ]; then c=""; fi
    # A full Win32_Process listing exiting 0 with no row
    # at all - not even the reader itself - is unreadable,
    # never a table that answered nobody.
    if [ "$FAKE618_MODE" = winemptycim ] && [ "$st" = dead ]; then exit 0; fi
    case "$*" in
      *"ParentProcessId ="*|*"ParentProcessId="*|*"ProcessId = 618002"*|*"ProcessId=618002"*)
        if [ -n "$c" ]; then printf '618002\t618001\t200000\n'; fi ;;
      *"-Filter"*)
        if [ -n "$h" ]; then printf '618001\t1\t%s\n' "$h"; fi ;;
      *Win32_Process*)
        if [ -n "$h" ]; then printf '618001\t1\t%s\n' "$h"; fi
        if [ -n "$c" ]; then printf '618002\t618001\t200000\n'; fi
        printf '618003\t1\t50000\n'
        # The stranger exits just after the listing that
        # named the standing child: the race itself.
        if [ "$FAKE618_MODE" = wingracerecycled ] && [ "$st" = stranger ]; then
          printf 'gone' > "$FAKE618_STATE"; fi ;;
    esac ;;
  recycled) printf '618001\t1\t999999\n' ;;
  notoken) printf '618001\t1\t\n' ;;
  netnomatch) case "$0" in *netstat*) exit 1 ;; esac ;;
  neterr) case "$0" in *netstat*) echo "netstat: access denied" >&2; exit 1 ;; esac ;;
  treehang|treeok|treeerr|treerecycled|treedirect|treechildrecycled)
    # One CIM table, told apart by pid and by the shape the
    # script asks for, as the real table answers: the root
    # worker and its plain child carry their own creation
    # ticks on every road, identity read and row alike, and
    # a pid the table does not name answers nobody. The old
    # fake answered the root's identity and ticks to every
    # filtered read, so when master's live-holder gate
    # re-read the descendant at the send it rightly refused
    # a child no real table would have described that way.
    # treechildrecycled is the race by time, not by query
    # shape: the first listing names the child in its listed
    # generation, and from then on every road - filtered or
    # a listing read again - names another holder's ticks.
    r=123456; c=123457
    if [ "$FAKE618_MODE" = treerecycled ]; then r=999999; c=1000000; fi
    if [ "$FAKE618_MODE" = treechildrecycled ] && [ -n "$FAKE618_STATE" ] && [ -f "$FAKE618_STATE" ]; then c=999999; fi
    case "$*" in
      *"/PID"*) ;;
      *"ProcessId = 618002"*|*"ProcessId=618002"*)
        case "$*" in
          *CommandLine*) printf 'perl child618.pl\t%s\n' "$c" ;;
          *) printf '618002\t618001\t%s\n' "$c" ;;
        esac ;;
      *"ProcessId = 618001"*|*"ProcessId=618001"*)
        # treedirect: the listing below agrees with the
        # captured generation whole, so the road reaches
        # the leaf proof; only this direct identity read
        # refuses, the right worker argv and scope under
        # another generation's ticks.
        d=$r; if [ "$FAKE618_MODE" = treedirect ]; then d=999999; fi
        case "$*" in
          *CommandLine*) printf 'collector-worker-foreground --name x618 --loop-pid 618000 --runtime key618\t%s\n' "$d" ;;
          *) printf '618001\t618000\t%s\n' "$d" ;;
        esac ;;
      *"-Filter"*) ;;
      *) if [ "$FAKE618_MODE" = treehang ]; then exec sleep 20; fi
         if [ "$FAKE618_MODE" = treeerr ]; then echo "CIM: access denied" >&2; exit 1; fi
         printf '618001\t618000\t%s\n618002\t618001\t%s\n' "$r" "$c"
         if [ "$FAKE618_MODE" = treechildrecycled ] && [ -n "$FAKE618_STATE" ]; then
           printf 'listed' > "$FAKE618_STATE"; fi ;;
    esac ;;
esac
exit 0
SH
    chmod 0755, $fake or die $!;
}

for my $name (qw(ps netstat lsof powershell ss)) {
    my $path = File::Spec->catfile( $fakebin, $win ? "$name.bat" : $name );
    open my $in, '<', $fake or die $!; local $/; my $body = <$in>; close $in;
    _write( $path, $body ); chmod 0755, $path;
}
# Real-process staging helper, spawned by open3, never a
# direct fork (t/246): a sleeper, an immediate exit, a
# session leader that exits with nobody in its group, and a
# session leader that spawns its child, names it in a file
# and exits, leaving a true orphan (or, the child exiting
# too, a group truly gone). POSIX cells only, as the cells
# that spawn it are. A setsid that fails exits nonzero and
# writes no child file, so staging failure names itself and
# can never stand as a premise.
my $helper = File::Spec->catfile( $tmp, 'helper618.pl' );
_write( $helper, <<'HELPER' );
use strict;
use warnings;
use IPC::Open3 qw(open3);
my ( $mode, $childfile, $readyfile ) = @ARGV;
if ( $mode eq 'hold-lock' ) {
    require Fcntl;
    open my $held, '>>', $childfile or die "$childfile: $!";
    flock( $held, Fcntl::LOCK_EX() ) or die "$childfile: $!";
    open my $ready_fh, '>', $readyfile or die "$readyfile: $!";
    print {$ready_fh} "ready\n" or die "$readyfile: $!";
    close $ready_fh or die "$readyfile: $!";
    select undef, undef, undef, 0.4;
    exit 0;
}
if ( $mode eq 'bounded-hang' ) {
    my $path = $ENV{FAKE618_LOG};
    if ( defined $path && open my $log_fh, '>>', $path ) {
        print {$log_fh} "PID=$$\n";
        close $log_fh;
    }
    sleep 20;
    exit 0;
}
if ( $mode eq 'sleep' ) { sleep 20; exit 0 }
if ( $mode eq 'exit' )  { exit 0 }
require POSIX;
if ( $mode eq 'session-exit' ) {
    POSIX::setsid() > 0 or exit 2;
    exit 0;
}
if ( $mode =~ /\Aleader-(sleep|exit)\z/ ) {
    POSIX::setsid() > 0 or exit 2;
    my $c = open3( my $in, my $out, my $err, $^X, $0, $1 );
    close $in;
    open my $cf, '>', $childfile or exit 3;
    print {$cf} $c;
    close $cf;
    exit 0;
}
if ( $mode eq 'session-sleep' ) {
    POSIX::setsid() > 0 or exit 2;
    sleep 30; exit 0;
}
if ( $mode eq 'worker-outgroup' ) {
    POSIX::setsid() > 0 or exit 2;
    my $c = open3( my $in, my $out, my $err, $^X, $0, 'session-sleep' );
    close $in;
    # The child file is written only once the child truly
    # stands in its own group, so the premise is waited for.
    my $until = time() + 10;
    select undef, undef, undef, 0.05
      while getpgrp($c) != $c && time() < $until;
    open my $cf, '>', $childfile or exit 3;
    print {$cf} $c;
    close $cf;
    sleep 30; exit 0;
}
if ( $mode eq 'worker-orphan' ) {
    POSIX::setsid() > 0 or exit 2;
    my $m = open3( my $in, my $out, my $err, $^X, $0, 'orphan-mid', $childfile );
    close $in; waitpid( $m, 0 );
    sleep 30; exit 0;
}
if ( $mode eq 'orphan-mid' ) {
    my $c = open3( my $in, my $out, my $err, $^X, $0, 'session-sleep' );
    close $in;
    my $until = time() + 10;
    select undef, undef, undef, 0.05 while getpgrp($c) != $c && time() < $until;
    open my $cf, '>', $childfile or exit 3;
    print {$cf} $c; close $cf;
    exit 0;
}
exit 4;
HELPER
my $driver = File::Spec->catfile( $tmp, 'driver.pl' );
_write( $driver, <<'PERL' );
use strict;
use warnings;
use POSIX qw(WNOHANG);
# Self-naming marks (Jenkins 1287, Windows): a driver hung
# the full 40 second parent bound with text=[] invoked=[],
# and nothing said where it stood. Arithmetic alone proved
# the block was before the cell or in Capture::Tiny/system 1
# before the .bat ever ran (the 15 second product bound
# would have answered), but a leg should name its own block,
# never leave it to arithmetic. Each mark is append-and-close
# at once, so the last mark standing when the parent kills a
# hung driver is the last thing the driver truly reached:
# boot in BEGIN, before any other module loads, then
# compiled, each product require, stubs, and the cell edges.
sub _mark618 {
    my ($name) = @_;
    my $path = $ENV{FAKE618_MARK};
    return if !defined $path || $path eq '';
    if ( open my $fh, '>>', $path ) { print {$fh} "$name\n"; close $fh }
    return;
}
BEGIN { _mark618('boot') }
# Reap -1 staging (hostile read, item 1): installed before
# any product module compiles, and only in the reap cells,
# so no other cell rides it. POSIX maps the product's real
# ending signal to -1 after sending the real signal. Windows
# maps a reaped root, or a root native waitpid reports as
# no longer waitable, to -1 only after taskkill completes
# successfully; until then the real waitpid keeps the root
# grace and fallback kill intact. In the reap shape
# TERM alone holds POSIX waitpid at 0 through the grace and
# only KILL turns it -1, so the grace and reap loops are
# judged on their own lines. Every -1 is counted: a loop
# treating -1 as down looks once, a loop burning its whole
# window looks hundreds of times, whatever the load does
# to the clock.
our %WAIT618;
BEGIN {
    if ( $ENV{FAKE618_WAITPID618} ) {
        *CORE::GLOBAL::kill = sub (@) {
            my ( $sig, @pids ) = @_;
            # The reap cell must reach the KILL branch even when a
            # platform would otherwise terminate the whole group on
            # TERM. Keep the real child standing for the bounded grace,
            # then send the real KILL so the -1 waitpid seam is judged
            # against an actually ended child on every Unix runner.
            my $hold_for_kill = defined $sig && $sig eq 'TERM'
              && ( $ENV{FAKE618_WAITPID618} || '' ) eq 'reap';
            my $sent = $hold_for_kill ? 1 : CORE::kill( $sig, @pids );
            if ( defined $sig && $sig ne '0' && $sig ne '' ) {
                for my $pid (@pids) {
                    my $abs = abs $pid;
                    $main::WAIT618{seen}{$abs}++;
                    if ( $^O eq 'MSWin32'
                        && $abs == ( $main::WAIT618{root_pid} || 0 ) )
                    {
                        $main::WAIT618{native_fallback} = 1;
                    }
                    if ( $^O eq 'MSWin32'
                        && $abs == ( $main::WAIT618{killer_pid} || 0 )
                        && ( $sig eq '9' || $sig eq 'KILL' ) )
                    {
                        $main::WAIT618{helper_kill} = 1;
                    }
                    if ( $ENV{FAKE618_WAITPID618} eq 'grace'
                        || $sig eq 'KILL' || $sig eq '9' )
                    {
                        $main::WAIT618{down}{$abs} = 1;
                    }
                    else { $main::WAIT618{termed}{$abs} = 1 }
                }
            }
            return $sent;
        };
        *CORE::GLOBAL::waitpid = sub {
            my ( $pid, $flags ) = @_;
            if ( $^O eq 'MSWin32'
                && $pid
                && $main::WAIT618{root_pid}
                && $pid == $main::WAIT618{root_pid} )
            {
                if ( $main::WAIT618{root_reaped} ) {
                    $main::WAIT618{minus}++;
                    $? = -1;
                    return -1;
                }
                my $result = CORE::waitpid( $pid, $flags || 0 );
                if ( $result == $pid ) {
                    $main::WAIT618{root_reaped_before_helper} = 1
                      if !$main::WAIT618{helper_wait_finished};
                    $main::WAIT618{root_reaped} = 1;
                    if ( $main::WAIT618{native_fallback} ) {
                        $main::WAIT618{fallback_ended} = 1;
                    }
                    elsif ( defined $main::WAIT618{taskkill_status}
                        && $main::WAIT618{taskkill_status} == 0 )
                    {
                        $main::WAIT618{tree_end} = 1;
                    }
                    $main::WAIT618{minus}++;
                    $? = -1;
                    return -1;
                }
                if ( $result < 0 ) {
                    if ( $main::WAIT618{native_fallback} ) {
                        $main::WAIT618{fallback_ended} = 1;
                    }
                    elsif ( $main::WAIT618{helper_wait_finished}
                        && defined $main::WAIT618{taskkill_status}
                        && $main::WAIT618{taskkill_status} == 0 )
                    {
                        # Native Windows waitpid can report that an
                        # externally terminated child is no longer
                        # waitable instead of returning its pid. The
                        # successful, already-reaped taskkill helper is
                        # the evidence that this is its tree-end result.
                        $main::WAIT618{tree_end} = 1;
                    }
                    $main::WAIT618{minus}++;
                }
                return $result;
            }
            if ( $^O eq 'MSWin32'
                && $pid
                && $main::WAIT618{killer_pid}
                && $pid == $main::WAIT618{killer_pid} )
            {
                if ( $ENV{FAKE618_WAITPID618} eq 'stalled-helper' ) {
                    $main::WAIT618{helper_wait_stalled}++;
                    return 0;
                }
                my $result = CORE::waitpid( $pid, $flags || 0 );
                if ( $result == $pid ) {
                    $main::WAIT618{helper_wait_finished} = 1;
                    $main::WAIT618{taskkill_status} = $? >> 8;
                    $main::WAIT618{tree_end} = 1
                      if $main::WAIT618{taskkill_status} == 0
                      && $main::WAIT618{root_reaped}
                      && !$main::WAIT618{native_fallback};
                }
                elsif ( $result < 0 ) {
                    $main::WAIT618{helper_wait_finished} = 1;
                }
                return $result;
            }
            if ( $pid && $main::WAIT618{down}{$pid} ) {
                $main::WAIT618{minus}++;
                $? = -1;
                return -1;
            }
            return 0 if $pid && $main::WAIT618{termed}{$pid};
            return CORE::waitpid( $pid, $flags || 0 );
        };
    }
}
use Time::HiRes qw(time sleep);
# Poll witness (Ruth re-check, item 1): the seam each wait
# loop judges records every look with its clock, so a
# check-once, sleep-the-whole-window, refuse fix is seen
# for what it is - one look - however true its timing and
# verdict stand. FAKE618_DIES flips that same seam from
# standing to gone that many seconds into the cell, the
# dies-mid-wait staging: a loop that really re-checks
# answers clean just after the death, a loop that slept
# whole refuses over a pid long gone.
my $start618;
my $deadline618;
my @polls618;
sub _poll618 { push @polls618, time(); return }
sub _standing618 {
    !defined $ENV{FAKE618_DIES} || !defined $start618
      || time() < $start618 + $ENV{FAKE618_DIES};
}
use IPC::Open3 qw(open3);
_mark618('compiled');
my ( $cell, $fake ) = @ARGV;
sub _finish618 {
    my ( $t0, $result, $err, $warnings ) = @_;
    $err = defined $err ? $err : '';
    $err =~ s/\s+/ /g;
    open my $ofh, '>>', $ENV{FAKE618_OUT} or die $!;
    print {$ofh} "ELAPSED=", sprintf("%.2f", time()-$t0), " RESULT=", ( defined $result ? $result : 'undef' ), " ERR=$err WARN=@{$warnings}\n";
    close $ofh;
    return;
}
# Premise cells, answered before any product module loads,
# so staging can never stand disguised as a product hang:
# boot618 is this driver, its stdio and its out file alone;
# capturefake adds exactly the road Jenkins 1287 left in
# doubt, Capture::Tiny around the asynchronous system 1
# spawn of the .bat fake on Windows (the plain list system
# on POSIX), still with no product code in the process. A
# red here names the staging; green here and a hung control
# below names a product require or the cell, and the marks
# say which.
if ( $cell eq 'boot618' || $cell eq 'capturefake' ) {
    my $t0 = time();
    _mark618('before-cell');
    my $result = eval {
        if ( $cell eq 'boot618' ) { 1 }
        else {
            require Capture::Tiny;
            _mark618('loaded-Capture-Tiny');
            my $status = -1;
            Capture::Tiny::capture( sub {
                if ( $^O eq 'MSWin32' ) {
                    my $pid = system 1, $fake, '/PID', '618001', '/F';
                    _mark618('capture-spawned');
                    if ( defined $pid && $pid > 0 ) { waitpid( $pid, 0 ); $status = $? }
                }
                else { $status = system $fake, '/PID', '618001', '/F' }
                return;
            } );
            _mark618('capture-done');
            defined $status && $status == 0 ? 1 : 0;
        }
    };
    my $err = $@ || '';
    _mark618('after-cell');
    _finish618( $t0, $result, $err, [] );
    exit 0;
}
my @spawn618_handles;
my $spawn618 = sub {
    my $pid = open3( my $in, my $out, my $err,
        $^X, $ENV{FAKE618_HELPER}, @_ );
    close $in;
    push @spawn618_handles, $out, $err;
    $pid;
};
require Developer::Dashboard::RuntimeManager;
_mark618('loaded-RuntimeManager');
require Developer::Dashboard::CollectorRunner;
_mark618('loaded-CollectorRunner');
require Developer::Dashboard::CommandRunner;
_mark618('loaded-CommandRunner');
require Developer::Dashboard::ProcessSupervision;
_mark618('loaded-ProcessSupervision');
require Developer::Dashboard::PageRuntime;
_mark618('loaded-PageRuntime');

sub _cleanup_owned_child {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid < 1;
    local $?;
    my $wait = waitpid( $pid, WNOHANG );
    return 0 if $wait != 0;
    my $sent = kill 9, $pid;
    waitpid( $pid, 0 );
    return $sent ? 1 : 0;
}

sub _cleanup_captured_process {
    my ( $pid, $expected_start ) = @_;
    return 0
      if !defined $pid || $pid !~ /\A\d+\z/ || $pid < 1
      || !defined $expected_start || $expected_start !~ /\A\d+\z/;
    my $current_start = Developer::Dashboard::PageRuntime::_saved_ajax_start_token($pid);
    return 0 if !defined $current_start || $current_start ne $expected_start;
    return kill( 9, $pid ) ? 1 : 0;
}
no warnings 'redefine';
my $real_pid_running =
  \&Developer::Dashboard::RuntimeManager::_pid_is_running;
*Developer::Dashboard::RuntimeManager::is_windows = sub { 1 };
*Developer::Dashboard::RuntimeManager::_taskkill_command = sub { $fake };
*Developer::Dashboard::RuntimeManager::_powershell_command = sub { $fake };
# Jenkins 1343, Windows: the netstat leaf handed the bare
# name 'netstat' to the bounded road, and CreateProcess
# finds System32 netstat.exe before PATH, so the .bat fake
# never ran and the hung and error netstat cells answered
# in 0.03 seconds, unjudged - a real scan of a free port
# standing where a hung one was staged. The seam is
# _netstat_command, the _taskkill_command and
# _powershell_command pattern whole, and nothing beyond
# that name is prescribed here. Where the product provides
# it, in either namespace a fix could call it through, it
# is stubbed to the fake netstat copy standing beside the
# taskkill fake (netstat.bat on MSWin32, netstat elsewhere,
# the fakebin copies above), so every netstat cell in this
# file - the hung census cell, portscanwinall, netcount,
# the no-match, error and 127 cells - judges the staged
# fake on a real Windows leg instead of the leg. A
# namespace that does not provide it is never given it
# here: creating the seam from the test would hide a
# missing import behind the stub that masked it.
my $fake_netstat618 = $fake;
$fake_netstat618 =~
  s/taskkill(?:\.bat)?\z/$^O eq 'MSWin32' ? 'netstat.bat' : 'netstat'/e;
my $netstat_seam_rm618 =
  Developer::Dashboard::RuntimeManager->can('_netstat_command') ? 1 : 0;
my $netstat_seam_ps618 =
  Developer::Dashboard::ProcessSupervision->can('_netstat_command') ? 1 : 0;
my $stub_netstat618 = sub {
    my ($value) = @_;
    *Developer::Dashboard::RuntimeManager::_netstat_command =
      sub { $value } if $netstat_seam_rm618;
    *Developer::Dashboard::ProcessSupervision::_netstat_command =
      sub { $value } if $netstat_seam_ps618;
    return;
};
$stub_netstat618->($fake_netstat618);
*Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
    _poll618()
      if $cell =~ /\A(?:teardownwait|supervisorwait|ensurecollector)\z/;
    _standing618() ? 1 : 0 };
*Developer::Dashboard::CollectorRunner::_taskkill_command = sub { $fake };
my $real_col_proof =
  \&Developer::Dashboard::CollectorRunner::_signal_proof_holds;
my $real_ajax =
  \&Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees;
my $real_census618 =
  \&Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees;
my $real_checked618 =
  \&Developer::Dashboard::RuntimeManager::_checked_proof;
my $real_proc_rows =
  \&Developer::Dashboard::RuntimeManager::_proc_tree_rows;
my $real_companion =
  \&Developer::Dashboard::RuntimeManager::_stop_websocket_companion;
my $proof = $ENV{FAKE618_PROOF} ? 1 : 0;
*Developer::Dashboard::CollectorRunner::_signal_proof_holds = sub { $proof };
*Developer::Dashboard::CommandRunner::_signal_proof_holds = sub { $proof };
# The deadline is armed at $t0 below, after the requires and
# the common stubs and setup definitions, never here: a slow
# require once ate a 2 second span before the cell ran,
# reddening an innocent product for the staging's own clock.
# Named bound: per-cell setup runs inside the timer, after
# $t0, so the inside figure is cell plus its own staging,
# never the product road alone. That staging is in-process
# stub work in the timed cells (the real-process cells spawn
# their sleepers inside it too, and their bounds are read
# with that named), so no bound below may be quoted as a
# product-only measurement.
my $span = $ENV{FAKE618_DEADLINE};
$Developer::Dashboard::ProcessSupervision::EXTERNAL_COMMAND_SECONDS = $ENV{FAKE618_PERCOMMAND} if defined $ENV{FAKE618_PERCOMMAND};
*Developer::Dashboard::CommandRunner::is_windows = sub { 1 };
my @warnings;
$SIG{__WARN__} = sub { push @warnings, @_ };
{
    package Fake618Config;
    sub collectors { return $_[0]->{collectors} }
}
my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
my $cr = bless {}, 'Developer::Dashboard::CollectorRunner';
_mark618('stubs');
{ package Fake618Store;
  sub mark_stopped { $_[0]->{marked} = 1; 1 }
  sub record_stopped { $_[0]->{marked} = 1; 1 }
  sub append_log_entry { 1 }
  sub state_root { '/root618' }
  sub home { '/home618' }
  sub state_root_key { 'key618' }
  sub collectors_root {
      return $_[0]->{dir} if defined $_[0]->{dir};
      my $root = $ENV{FAKE618_OUT} || '.';
      $root =~ s{[/\\][^/\\]+\z}{};
      return $root;
  }
  sub ajax_spawn_records_dir { $_[0]->{dir} } }
$cr->{paths} = bless {}, 'Fake618Store';
# Blast-radius staging: the identity readers, the managed
# gate, the worker gate, stop_loop and the record files are
# the real product; only the surroundings are staged. The
# environ reads nothing (the Linux loop's own title write
# overwrote it), procfs reads nothing, so the external
# title/identity scan - ps or CIM - is the one channel that
# can prove the holder, and the record carries no token to
# prove it either. The holder is this driver, live by
# kill 0, and stands until a proven signal is sent, so a
# fix that re-judges liveness before refusing is judged on
# a truly live pid, never a staged corpse.
# An ANSWERED census, never undef: undef is the unknown
# shape 618 refuses on, so a control stubbing it clean
# proved a clean stop over a group nobody censused. The
# leader alone stands listed, no member proven or refused;
# the group KILL verdict is read off that same census.
my $answered_census = sub {
    my ( undef, $pid ) = @_;
    my $row = { pid => $pid + 0, ppid => 1, pgid => $pid + 0,
                state => 'S', ticks => 123, started => 123456 };
    return { rows => [$row], listed => [$row], proven => [], refused => [] };
};
my $kill_from_census = sub {
    my ( $self, $pid, $generation, $recorded ) = @_;
    my $c = $self->_census_group_members( $pid, $generation, $recorded );
    return ("group $pid") if !$c;
    return map { $_->{pid} } @{ $c->{refused} };
};
my $setup_scan = sub {
    my ($w) = @_;
    *Developer::Dashboard::CollectorRunner::is_windows = sub { $w };
    *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { undef };
    *Developer::Dashboard::CollectorRunner::_read_process_env_marker = sub { undef };
    *Developer::Dashboard::CollectorRunner::_powershell_command = sub { $fake };
    *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { 1 };
    *Developer::Dashboard::CollectorRunner::_reap_child_process = sub { 0 };
    *Developer::Dashboard::CollectorRunner::_loop_start_token = sub { { ticks => 123 } };
    *Developer::Dashboard::CollectorRunner::_census_group_members = $answered_census;
    *Developer::Dashboard::CollectorRunner::_kill_proven_group_members = $kill_from_census;
    # The Windows tree is answered too, the worker alone in
    # its staged generation (ticks 123), so the real
    # _taskkill_verified_worker judges a listed root instead
    # of a clean verdict stubbed over an unlisted tree.
    *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows =
      sub { [ { pid => $$, ppid => 1, started => '123' } ] };
    my $gone = 0;
    *Developer::Dashboard::CollectorRunner::_pid_is_running = sub { $gone ? 0 : 1 };
    *Developer::Dashboard::CollectorRunner::_signal_proven = sub { $gone = 1; 1 };
    $cr->{paths}      = bless {}, 'Fake618Store';
    $cr->{collectors} = bless { marked => 0 }, 'Fake618Store';
};

my @seen;
my $see = sub { push @seen, $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE };
my $setup_web = sub {
    *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    *Developer::Dashboard::RuntimeManager::_progress_emit = sub { 1 };
    *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { $see->(); 1 };
    *Developer::Dashboard::RuntimeManager::web_state = sub { {} };
    *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { 7890 };
    *Developer::Dashboard::RuntimeManager::running_web = sub { undef };
    *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { () };
    *Developer::Dashboard::RuntimeManager::_proven_own_pids = sub { {} };
    *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { () };
    # Answered, not empty-or-unknown: one unrelated row, so
    # no staged pid stands in a listing that truly answered.
    *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
      sub { [ { pid => 618900, ppid => 1, pgid => 618900, state => 'S', ticks => 1, started => 1 } ] };
    *Developer::Dashboard::RuntimeManager::_find_web_processes = sub { () };
    *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees = sub { 1 };
    *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { () };
    *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { () };
    *Developer::Dashboard::RuntimeManager::_wait_for_unix_web_shutdown = sub { 0 };
    *Developer::Dashboard::RuntimeManager::_wait_for_web_teardown_bound = sub { 1 };
    *Developer::Dashboard::RuntimeManager::_identity_unchanged = sub { () };
    *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { 0.01 };
    *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { 1 };
    *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { 1 };
    *Developer::Dashboard::RuntimeManager::_web_start_processes_for_port = sub { () };
    *Developer::Dashboard::RuntimeManager::_stop_web_late_generations = sub { $see->(); {} };
    *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { $see->(); 1 };
    *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { 1 };
    *Developer::Dashboard::RuntimeManager::_gated_signal = sub { 1 };
    *Developer::Dashboard::RuntimeManager::_checked_proof = sub { {} };
};
my $setup_col = sub {
    *Developer::Dashboard::RuntimeManager::_collector_stop_targets = sub { $see->(); () };
    *Developer::Dashboard::RuntimeManager::_stop_collector_supervisor = sub { $see->(); 1 };
    *Developer::Dashboard::RuntimeManager::_remove_collector_supervisor_targets = sub { $see->(); 1 };
};
my $same_seen = sub {
    @seen >= 2 && defined $seen[0]
      && !grep { !defined $_ || $_ != $seen[0] } @seen;
};
my $encode = sub {
    my ( $before, $after_ok, $extra ) = @_;
    return 'undef' if !@seen || !defined $seen[0];
    sprintf '%d/%d/%d/%d/%d', int( $seen[0] - $before + 0.5 ),
      $same_seen->() ? 1 : 0, $after_ok ? 1 : 0, $extra ? 1 : 0,
      scalar @seen;
};
my $t0 = time();
$start618 = $t0;
$deadline618 = defined $span ? $t0 + $span : undef;
$Developer::Dashboard::ProcessSupervision::STOP_DEADLINE = $t0 + $span
  if defined $span;
_mark618('before-cell');
my $result = eval {
    if ( $cell eq 'send' ) { $rt->_send_signal( 'KILL', 618001 ) }
    elsif ( $cell eq 'exact' ) { $rt->_kill_exact_pids( 618001 .. 618008 ) }
    elsif ( $cell eq 'collector' ) {
        $cr->_signal_proven( 'TASKKILL', 618001, { kind => 'x' } ) }
    elsif ( $cell eq 'command' ) {
        Developer::Dashboard::CommandRunner::_signal_proven(
            'TASKKILL', 618001, { kind => 'x' } ) }
    elsif ( $cell eq 'tree' ) {
        my $rows = $rt->_windows_process_tree_rows;
        $rows ? scalar @{$rows} : 'undef' }
    elsif ( $cell eq 'ps' ) { scalar $rt->_ps_processes }
    elsif ( $cell eq 'default' ) {
        my $v = $Developer::Dashboard::ProcessSupervision::EXTERNAL_COMMAND_SECONDS;
        defined $v ? $v : 'undef' }
    elsif ( $cell eq 'ceiling' ) {
        my @seen;
        *Developer::Dashboard::RuntimeManager::stop_web = sub { push @seen, $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE; undef };
        *Developer::Dashboard::RuntimeManager::stop_collectors = sub { push @seen, $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE; () };
        my $before = time(); $rt->stop_all;
        !defined $seen[0] ? 'undef' : sprintf( '%d/%d', int( $seen[0] - $before + 0.5 ), ( defined $seen[1] && $seen[1] == $seen[0] ) ? 1 : 0 ) }
    elsif ( $cell eq 'constant' ) { $Developer::Dashboard::RuntimeManager::STOP_CEILING_SECONDS // 'undef' }
    elsif ( $cell eq 'ajax' ) {
        *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { ( { pid => 618001, file => '/nonexistent618' } ) };
        *Developer::Dashboard::RuntimeManager::_record_proves_pid = sub { 1 };
        # Keep the Windows branch's listing answered while the
        # staged taskkill fake refuses. The verdict under test is
        # the failed KILL, not a missing CIM listing.
        *Developer::Dashboard::RuntimeManager::_windows_process_tree_rows =
          sub { [ { pid => 618001, ppid => 1, started => '123456' } ] };
        $rt->_terminate_recorded_ajax_trees }
    elsif ( $cell eq 'netstat' ) { scalar $rt->_listener_pids_for_port_via_netstat(7890) }
    elsif ( $cell eq 'lsof' ) { scalar $rt->_listener_pids_for_port_via_lsof(7890) }
    elsif ( $cell eq 'cmdcensus' ) { my $r = Developer::Dashboard::CommandRunner::_process_census_rows(); $r ? scalar @{$r} : 'undef' }
    elsif ( $cell eq 'colcensus' ) {
        *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { undef };
        my $r = $cr->_process_group_census_rows; $r ? scalar @{$r} : 'undef' }
    elsif ( $cell eq 'posixps' ) {
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        scalar $rt->_ps_processes }
    elsif ( $cell eq 'title' ) {
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        *Developer::Dashboard::RuntimeManager::_procfs_available = sub { 0 };
        my $t = $rt->_read_process_title(618001); defined $t ? length $t : 'undef' }
    elsif ( $cell eq 'directweb' ) {
        $setup_web->();
        my $before = time(); my $ret = $rt->stop_web;
        $encode->( $before,
            !defined $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE,
            !defined $ret ) }
    elsif ( $cell eq 'directcol' || $cell eq 'directcolnames' ) {
        $setup_col->();
        my $before = time();
        my @ret = $cell eq 'directcol' ? $rt->stop_collectors
          : $rt->stop_collectors( names => ['x618'], structured => 1 );
        $encode->( $before,
            !defined $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE,
            !@ret ) }
    elsif ( $cell eq 'directall' ) {
        $setup_web->(); $setup_col->();
        my $before = time(); my $ret = $rt->stop_all;
        $encode->( $before,
            !defined $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE,
            ref $ret eq 'HASH' ) }
    elsif ( $cell eq 'inheritweb' || $cell eq 'inheritcol' ) {
        my $preset = $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE;
        if ( $cell eq 'inheritweb' ) { $setup_web->(); $rt->stop_web }
        else { $setup_col->(); $rt->stop_collectors }
        my $after = $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE;
        sprintf '%d/%d/%d',
          ( @seen >= 2 && defined $preset
              && !grep { !defined $_ || $_ != $preset } @seen ) ? 1 : 0,
          ( defined $after && defined $preset && $after == $preset ) ? 1 : 0,
          scalar @seen }
    elsif ( $cell eq 'diecol' ) {
        $setup_col->();
        *Developer::Dashboard::RuntimeManager::_stop_collector_supervisor =
          sub { $see->(); die "sentinel618\n" };
        my $before = time();
        my $ok = eval { $rt->stop_collectors; 1 };
        my $died = !$ok && $@ =~ /sentinel618/;
        $encode->( $before,
            !defined $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE,
            $died ) }

    elsif ( $cell eq 'dieweb' || $cell eq 'dieall' ) {
        # Die-clearing beyond the collector entry: the web
        # entry dies in its ajax cash-out, stop_all in its
        # collector supervisor after the web phase. Each
        # clears only the deadline it set itself.
        $setup_web->();
        $setup_col->() if $cell eq 'dieall';
        if ( $cell eq 'dieweb' ) {
            *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees =
              sub { $see->(); die "sentinel618\n" };
        }
        else {
            *Developer::Dashboard::RuntimeManager::_stop_collector_supervisor =
              sub { $see->(); die "sentinel618\n" };
        }
        my $before = time();
        my $ok = eval { $cell eq 'dieweb' ? $rt->stop_web : $rt->stop_all; 1 };
        my $died = !$ok && $@ =~ /sentinel618/;
        $encode->( $before,
            !defined $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE,
            $died ) }
    elsif ( $cell eq 'pkill' ) {
        *Developer::Dashboard::RuntimeManager::_ps_processes = sub { ( { pid => 618001, args => 'x618 burst' } ) };
        *Developer::Dashboard::RuntimeManager::_proc_owned_by_current_user = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_read_process_env_marker = sub { '/root618' };
        *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub { { 618001 => 'ticks=123456' } };
        $rt->_pkill_perl( 'x618', {}, { runtime_root => '/root618' } ) }
    elsif ( $cell eq 'ss' ) {
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        scalar $rt->_listener_pids_for_port(7890) }
    elsif ( $cell eq 'pslistener' ) {
        *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_netstat = sub { () };
        scalar $rt->_listener_pids_for_port(7890) }
    elsif ( $cell eq 'foreignps' ) {
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { undef };
        scalar $rt->_foreign_listener_pids( 618000, 618001 ) }
    elsif ( $cell eq 'identityps' ) {
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { undef };
        *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { undef };
        my $r = $rt->_identity_snapshot(618001);
        defined $r->{618001} ? 1 : 'undef' }
    elsif ( $cell eq 'rtstate' ) {
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        *Developer::Dashboard::RuntimeManager::_procfs_available = sub { 0 };
        my $t = $rt->_read_process_state(618001); defined $t ? $t : 'undef' }
    elsif ( $cell eq 'colidentity' || $cell eq 'coltitlewin' ) {
        *Developer::Dashboard::CollectorRunner::_powershell_command = sub { $fake };
        *Developer::Dashboard::CollectorRunner::is_windows = sub { 1 };
        *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { undef };
        if ( $cell eq 'colidentity' ) {
            my @r = $cr->_worker_process_identity(618001);
            defined $r[0] ? 1 : 'undef' }
        else {
            my $t = $cr->_read_process_title(618001);
            defined $t ? length $t : 'undef' } }
    elsif ( $cell eq 'colcreation' || $cell eq 'coltitleposix' || $cell eq 'colstate' ) {
        *Developer::Dashboard::CollectorRunner::is_windows = sub { 0 };
        *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { undef };
        my $t = $cell eq 'colcreation' ? $cr->_process_creation_epoch_posix(618001)
          : $cell eq 'coltitleposix' ? $cr->_read_process_title(618001)
          : $cr->_read_process_state(618001);
        defined $t ? 1 : 'undef' }

    elsif ( $cell =~ /\Aportscan/ || $cell eq 'listenerwin' ) {
        if ( $cell eq 'portscan' ) {
            *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        }
        else {
            *Developer::Dashboard::RuntimeManager::_port_accepting_connections = sub { 1 };
            *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_netstat = sub { () }
              if $cell ne 'portscanwinall';
        }
        if ( $cell eq 'listenerwin' ) {
            my @pids = $rt->_listener_pids_for_port(61987);
            scalar @pids
        }
        else { my $v = $rt->_wait_for_port_release(61987); $v ? 1 : 0 } }
    elsif ( $cell =~ /\Apkillscan/ ) {
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 }
          if $cell eq 'pkillscan';
        my $v = $rt->_pkill_perl( 'x618', {}, { runtime_root => '/root618' } );
        $v ? 1 : 0 }
    elsif ( $cell eq 'teardownwait' || $cell eq 'teardowngone' ) {
        *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { 0 }
          if $cell eq 'teardowngone';
        my $v = $rt->_wait_for_web_teardown_bound(618001); $v ? 1 : 0 }
    elsif ( $cell eq 'latewatch' || $cell eq 'lateclear' ) {
        my $live = $cell eq 'latewatch';
        *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
          sub { _poll618(); $live && _standing618() ? (618001) : () };
        *Developer::Dashboard::RuntimeManager::_proven_serve_listeners =
          sub { $live && _standing618() ? (618001) : () };
        *Developer::Dashboard::RuntimeManager::_web_start_processes_for_port = sub { () };
        *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
          sub { _standing618()
              ? [ { pid => 618001, ppid => 1, ticks => 123, state => 'S' } ]
              : [ { pid => 618900, ppid => 1, ticks => 1, state => 'S' } ] };
        *Developer::Dashboard::RuntimeManager::_gated_signal = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_checked_proof = sub { {} };
        *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { 1 };
        my $r = $rt->_stop_web_late_generations( 61987, [], 1 );
        ( ref $r eq 'HASH' && $r->{618001} ) ? 'standing618001' : 'clean' }
    elsif ( $cell eq 'portwait' || $cell eq 'winprovenwait' ) {
        *Developer::Dashboard::RuntimeManager::_listener_pids_for_port =
          sub { _poll618(); _standing618() ? (618001) : () };
        *Developer::Dashboard::RuntimeManager::_proven_serve_listeners =
          sub { _standing618() ? (618001) : () };
        *Developer::Dashboard::RuntimeManager::_web_start_processes_for_port = sub { () };
        my $v = $cell eq 'portwait' ? $rt->_wait_for_port_release(61987)
          : $rt->_wait_for_windows_proven_port_release(61987);
        $v ? 1 : 0 }
    elsif ( $cell =~ /\Aajax(?:posix|grace|none)\z/ ) {
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        my $admitted = 0;
        my $record_path = "$ENV{FAKE618_OUT}.record";
        my $second_path = "$ENV{FAKE618_OUT}.second.record";
        my $record = {
            pid => 618001, pgid => 618001, starttime => '123456',
            file => $record_path, stored_pairs => [],
        };
        my $second = {
            pid => 618002, pgid => 618002, starttime => '123457',
            file => $second_path, stored_pairs => [],
        };
        for my $entry ( $record, $second ) {
            open my $fh, '>', $entry->{file} or die "$entry->{file}: $!";
            print {$fh} "pid=$entry->{pid}\npgid=$entry->{pgid}\nstarttime=$entry->{starttime}\n"
              or die "$entry->{file}: $!";
            close $fh or die "$entry->{file}: $!";
        }
        *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records =
          sub {
            return () if $cell eq 'ajaxnone';
            return ( {%$record}, {%$second} ) if $admitted;
            return ( {%$record} );
          };
        *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
          sub { [ { pid => 618900, ppid => 1, pgid => 618900, state => 'S', ticks => 1, started => 1 } ] };
        *Developer::Dashboard::RuntimeManager::_ajax_record_targets = sub { [] };
        *Developer::Dashboard::RuntimeManager::_ajax_record_roots = sub { {} };
        *Developer::Dashboard::RuntimeManager::_write_ajax_spawn_record = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_signal_ajax_record = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_ajax_record_anything_standing =
          sub { _poll618() if $cell eq 'ajaxposix';
                $cell eq 'ajaxgrace' ? $admitted
                  : _standing618() ? 1 : 0 };
        *Developer::Dashboard::RuntimeManager::_admit_ajax_records_published_since = sub {
            return ( [], undef, 0 ) if $cell ne 'ajaxgrace' || $admitted;
            $admitted = 1;
            ( [ {%$second, targets => [], roots => {}} ], [], 0 );
        };
        my $v = $rt->_terminate_recorded_ajax_trees; $v ? 1 : 0 }
    elsif ( $cell eq 'supervisorwait' ) {
        *Developer::Dashboard::RuntimeManager::_collector_supervisor_running = sub { 618001 };
        *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub { { 618001 => 123 } };
        *Developer::Dashboard::RuntimeManager::_gated_signal = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_checked_proof = sub { {} };
        *Developer::Dashboard::RuntimeManager::_identity_unchanged = sub { (618001) };
        *Developer::Dashboard::RuntimeManager::_reap_child_process = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_generation_state = sub { 'standing' };
        *Developer::Dashboard::RuntimeManager::_cleanup_collector_supervisor_files = sub { 1 };
        my $v = $rt->_stop_collector_supervisor;
        ref($v) eq 'HASH' && ( $v->{status} // '' ) eq 'left standing'
          ? 0 : defined $v ? 1 : 0 }
    elsif ( $cell eq 'ensurecollector' ) {
        *Developer::Dashboard::RuntimeManager::_same_pid_namespace = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_collector_pid_proven = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub { { 618001 => 123 } };
        *Developer::Dashboard::RuntimeManager::_gated_signal = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_checked_proof = sub { {} };
        *Developer::Dashboard::RuntimeManager::_identity_unchanged = sub { (618001) };
        *Developer::Dashboard::RuntimeManager::_reap_child_process = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_generation_state = sub { 'standing' };
        my $v = $rt->_ensure_collector_pid_stopped( 'x618', 618001 ); $v ? 1 : 0 }
    elsif ( $cell eq 'winshutdown' ) {
        # The real Windows shutdown loop inside stop_web: the
        # recorded pid is this driver, so the unmocked shutdown
        # check reads it live on every poll. Only the seams
        # around it are staged; signals go nowhere.
        my $shutdown_sleep_calls = 0;
        *Developer::Dashboard::RuntimeManager::sleep = sub {
            $shutdown_sleep_calls++;
            Time::HiRes::sleep( $_[0] );
        };
        *Developer::Dashboard::RuntimeManager::_progress_emit = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { 1 };
        *Developer::Dashboard::RuntimeManager::web_state = sub { { pid => $$, port => 61987 } };
        *Developer::Dashboard::RuntimeManager::running_web = sub { undef };
        *Developer::Dashboard::RuntimeManager::_recorded_web_pid_trusted = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { () };
        *Developer::Dashboard::RuntimeManager::_proven_own_pids = sub { {} };
        *Developer::Dashboard::RuntimeManager::_ps_processes = sub { () };
        *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { () };
        *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { () };
        *Developer::Dashboard::RuntimeManager::_identity_gate =
          sub { my ( $s, $pids ) = @_; +{ map { $_ => 1 } @{$pids} } };
        *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub { {} };
        *Developer::Dashboard::RuntimeManager::_gated_signal = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_checked_proof = sub { {} };
        *Developer::Dashboard::RuntimeManager::_identity_unchanged = sub { () };
        *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_generation_state = sub { 'standing' };
        *Developer::Dashboard::RuntimeManager::_cleanup_web_files = sub { 1 };
        # Counting wrapper, never a double: the real check
        # still reads this driver live by kill 0 on every
        # look; only the looks themselves are witnessed.
        my $real_shutdown =
          \&Developer::Dashboard::RuntimeManager::_wait_for_windows_web_shutdown;
        *Developer::Dashboard::RuntimeManager::_wait_for_windows_web_shutdown =
          sub { _poll618(); $real_shutdown->(@_) };
        my $v = $rt->stop_web;
        _mark618("shutdown-sleep-calls=$shutdown_sleep_calls");
        defined $v && $v ? 1 : 0 }
    elsif ( $cell eq 'collectorgroup' || $cell eq 'collectorworkers'
            || $cell eq 'collectorloop' ) {
        *Developer::Dashboard::CollectorRunner::is_windows = sub { 0 };
        *Developer::Dashboard::CollectorRunner::_pid_is_running =
          sub { _poll618(); _standing618() ? 1 : 0 };
        *Developer::Dashboard::CollectorRunner::_signal_proven = sub { 1 };
        *Developer::Dashboard::CollectorRunner::_loop_start_token = sub { { ticks => 123 } };
        *Developer::Dashboard::CollectorRunner::_generation_at_kill = sub { 'exact' };
        *Developer::Dashboard::CollectorRunner::_reap_child_process = sub { 0 };
        if ( $cell eq 'collectorgroup' ) {
            *Developer::Dashboard::CollectorRunner::_census_group_members = sub {
                { proven => [ { pid => 618002 } ], refused => [],
                  listed => [ { pid => 618002 } ] } };
            *Developer::Dashboard::CollectorRunner::_signal_census_members = sub { () };
            my @v = $cr->_kill_proven_group_members( 618001, { ticks => 123 }, undef );
            @v ? 'standing618002' : 'clean'
        }
        elsif ( $cell eq 'collectorworkers' ) {
            *Developer::Dashboard::CollectorRunner::_active_worker_tokens = sub { {} };
            *Developer::Dashboard::CollectorRunner::_worker_pid_is_verified = sub { 1 };
            *Developer::Dashboard::CollectorRunner::_census_group_members = $answered_census;
            *Developer::Dashboard::CollectorRunner::_kill_proven_group_members = $kill_from_census;
            my $v = $cr->_terminate_loop_workers(
                { 618001 => 1 }, { name => 'x618', loop_pid => 618000 } );
            $v ? 1 : 0
        }
        else {
            *Developer::Dashboard::CollectorRunner::_pidfile = sub { '/nonexistent618/x.pid' };
            *Developer::Dashboard::CollectorRunner::_statefile = sub { '/nonexistent618/x.json' };
            *Developer::Dashboard::CollectorRunner::_find_running_loop = sub { 618001 };
            *Developer::Dashboard::CollectorRunner::_state_active_worker_pids = sub { (618002) };
            *Developer::Dashboard::CollectorRunner::_same_pid_namespace = sub { 1 };
            *Developer::Dashboard::CollectorRunner::_is_managed_loop = sub { 1 };
            *Developer::Dashboard::CollectorRunner::_census_group_members = $answered_census;
            *Developer::Dashboard::CollectorRunner::_kill_proven_group_members = $kill_from_census;
            *Developer::Dashboard::CollectorRunner::_terminate_loop_workers = sub { 1 };
            *Developer::Dashboard::CollectorRunner::_state_recorded_at = sub { undef };
            $cr->{collectors} = bless { marked => 0 }, 'Fake618Store';
            my $v = $cr->stop_loop('x618'); defined $v && $v ? 1 : 0
        } }
    elsif ( $cell eq 'wintreewait' ) {
        # The Windows proven-descendant wait in
        # _terminate_loop_workers, the one sleep wait the
        # POSIX collectorworkers cell can never reach: there
        # tree_proven is empty and the loop lasts at once.
        # Two workers, each with one proven descendant
        # standing on every poll, so an uncharged wait is
        # paid per pid, never once. Only the surroundings
        # are staged, at the same seams collectorworkers
        # uses; the tree verdict is answered, one proven
        # descendant per root, nothing refused.
        # Pid-aware (Ruth attack, 67d9d210): a pid-blind
        # seam let the workers' own charged waits eat the
        # clock and the death, so deleting the descendant
        # wait whole greened every cell. A worker runs
        # through the gate, then is gone once its taskkill
        # has answered - taskkill returning is the root
        # dead - so neither charged worker wait spends a
        # poll and the descendant loop is the only wait
        # left standing. Descendants alone follow
        # FAKE618_DIES, and only descendant looks are
        # witnessed, so deletion refuses over a descendant
        # standing at entry in the dies cell, check-once
        # shows one look crossing, and the crossing premise
        # is the target loop itself.
        my %taskkilled618;
        my %descendant618 = ( 618002 => 1, 618004 => 1 );
        *Developer::Dashboard::CollectorRunner::is_windows = sub { 1 };
        *Developer::Dashboard::CollectorRunner::_pid_is_running = sub {
            my ( undef, $pid ) = @_;
            if ( $descendant618{$pid} ) {
                _poll618();
                return _standing618() ? 1 : 0;
            }
            return $taskkilled618{$pid} ? 0 : 1;
        };
        *Developer::Dashboard::CollectorRunner::_signal_proven = sub { 1 };
        *Developer::Dashboard::CollectorRunner::_loop_start_token =
          sub { { ticks => 123 } };
        *Developer::Dashboard::CollectorRunner::_generation_at_kill = sub { 'exact' };
        *Developer::Dashboard::CollectorRunner::_reap_child_process = sub { 0 };
        *Developer::Dashboard::CollectorRunner::_active_worker_tokens = sub { {} };
        *Developer::Dashboard::CollectorRunner::_worker_pid_is_verified = sub { 1 };
        *Developer::Dashboard::CollectorRunner::_taskkill_verified_worker =
          sub { my ( undef, $pid ) = @_;
                $taskkilled618{$pid} = 1;
                { root_refused => 0, refused => [], proven => [ $pid + 1 ] } };
        my $v = $cr->_terminate_loop_workers(
            { 618001 => 1, 618003 => 1 },
            { name => 'x618', loop_pid => 618000 } );
        $v ? 1 : 0 }
    elsif ( $cell =~ /\Aloopscan(win)?\z/ ) {
        $setup_scan->( $1 ? 1 : 0 );
        my $dir = $ENV{FAKE618_OUT}; $dir =~ s{[/\\][^/\\]+\z}{};
        my $pidfile = "$dir/x618.pid"; my $statefile = "$dir/x618.json";
        *Developer::Dashboard::CollectorRunner::_pidfile   = sub { $pidfile };
        *Developer::Dashboard::CollectorRunner::_statefile = sub { $statefile };
        open my $pf, '>', $pidfile or die $!; print {$pf} "$$\n"; close $pf;
        open my $sf, '>', $statefile or die $!;
        # Keep a complete, unchanged record snapshot whose generation does
        # not match the live token stub. The successful control must prove
        # the loop through its title scan, while cleanup can still compare
        # the exact persisted snapshot. A hung scan must not fall back to
        # this stale token and claim the loop.
        print {$sf} qq({"pid":$$,"name":"x618","process_name":"d2 collector: x618",)
          . qq("status":"running","kind":"collector","startticks":"999","active_worker_pids":[]});
        close $sf;
        my $v = eval { $cr->stop_loop('x618') };
        my $died = $@; push @warnings, $died if $died;
        sprintf '%s/%d/%d',
          $died ? 'die' : !defined $v ? 'undef' : $v == $$ ? 'pid' : $v,
          ( -f $pidfile && -f $statefile ) ? 1 : 0,
          $cr->{collectors}->{marked} ? 1 : 0 }
    elsif ( $cell =~ /\Aworkerscan(win)?\z/ ) {
        $setup_scan->( $1 ? 1 : 0 );
        my $active = { $$ => 1 };
        my $v = eval { $cr->_terminate_loop_workers( $active,
            { name => 'x618', loop_pid => 618000 } ) };
        my $died = $@; push @warnings, $died if $died;
        sprintf '%s/%d', $died ? 'die' : $v ? 1 : 0,
          exists $active->{$$} ? 1 : 0 }
    elsif ( $cell eq 'session' ) {
        my $v = Developer::Dashboard::CommandRunner::_teardown_command_group(618001);
        $v ? 1 : 0 }
    elsif ( $cell eq 'sessionlive' ) {
        # Own session first: a leg whose harness stands in
        # session 0 still gives the child a real sid to be
        # censused under.
        require POSIX; POSIX::setsid();
        my $child = $spawn618->('sleep');
        $ENV{FAKE618_EMIT} = $child;
        my $sid = Developer::Dashboard::CommandRunner::_own_session();
        my $v = $sid && $sid > 1
          ? Developer::Dashboard::CommandRunner::_teardown_command_group($sid)
          : 'nosid';
        _cleanup_owned_child($child);
        $v eq 'nosid' ? $v : $v ? 1 : 0 }
    elsif ( $cell eq 'bounded' ) {
        Developer::Dashboard::ProcessSupervision::_bounded_system($fake);
        $? >> 8 }
    elsif ( $cell eq 'helperedges' ) {
        {
            package BuiltinSleep618;
            sub sleep { CORE::sleep( $_[0] ) }
            sub run { Developer::Dashboard::ProcessSupervision::_charged_sleep(0.03) }
        }
        my $t0 = Time::HiRes::time();
        BuiltinSleep618::run();
        my $elapsed = Time::HiRes::time() - $t0;
        local $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE =
          Time::HiRes::time() + 2;
        my $fallthrough = eval {
            Developer::Dashboard::ProcessSupervision::_refuse_unknown_stop_scan(
                127, 'resolver test', qq{Can't exec "scan": absent\n}, '' );
            1;
        } ? 1 : 0;
        my ( $seam_called, $seam_seconds, $seam_result ) = ( 0, 0, 0 );
        $seam_result = Developer::Dashboard::ProcessSupervision::_charged_sleep(
            0.03,
            sub {
                $seam_called = 1;
                $seam_seconds = $_[0];
                return 7;
            }
        );
        sprintf '%.3f/%d/%d/%.3f/%d', $elapsed, $fallthrough,
          $seam_called, $seam_seconds, $seam_result }
    elsif ( $cell eq 'recordlock' ) {
        require Fcntl;
        my $record = "$ENV{FAKE618_OUT}.record";
        my $lock = "$record.lock";
        my $record_dir = "${record}.dir";
        my ( $read_locked, $rename_locked ) = ( 0, 0 );
        $rt->{paths} = bless { dir => $record_dir }, 'Fake618Store';
        mkdir $record_dir or die $!;
        *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub {
            open my $probe, '>>', $lock or die $!;
            $read_locked = !flock( $probe, Fcntl::LOCK_EX() | Fcntl::LOCK_NB() );
            flock( $probe, Fcntl::LOCK_UN() ) if !$read_locked;
            close $probe;
            return ();
        };
        *Developer::Dashboard::RuntimeManager::_rename_path = sub {
            open my $probe, '>>', $lock or die $!;
            $rename_locked = !flock( $probe, Fcntl::LOCK_EX() | Fcntl::LOCK_NB() );
            flock( $probe, Fcntl::LOCK_UN() ) if !$rename_locked;
            close $probe;
            return CORE::rename( $_[1], $_[2] );
        };
        my $written = $rt->_write_ajax_spawn_record({
            pid => 618001, pgid => 618001, starttime => '123456',
            file => $record, stored_pairs => [], census_unjudged => 1,
        });
        sprintf '%d/%d/%d', $written ? 1 : 0, $read_locked, $rename_locked }
    elsif ( $cell eq 'recordlockdeadline' ) {
        require Fcntl;
        require Time::HiRes;
        my $record = "$ENV{FAKE618_OUT}.record";
        my $lock = "$record.lock";
        my $ready = "$ENV{FAKE618_OUT}.lock-ready";
        my $locker = fork();
        die "fork lock holder failed: $!" if !defined $locker;
        if ( !$locker ) {
            open my $fh, '>>', $lock or die $!;
            flock( $fh, Fcntl::LOCK_EX() ) or die $!;
            open my $signal, '>', $ready or die $!;
            print {$signal} "ready\n";
            close $signal or die $!;
            Time::HiRes::sleep(0.4);
            exit 0;
        }
        my $until = Time::HiRes::time() + 2;
        while ( !-f $ready && Time::HiRes::time() < $until ) {
            Time::HiRes::sleep(0.01);
        }
        die 'lock holder did not acquire the record lock' if !-f $ready;
        local $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE =
          Time::HiRes::time() + 0.05;
        my $started = Time::HiRes::time();
        my $written = $rt->_write_ajax_spawn_record({
            pid => 618001, pgid => 618001, starttime => '123456',
            file => $record, stored_pairs => [], census_unjudged => 1,
        });
        my $elapsed = Time::HiRes::time() - $started;
        waitpid( $locker, 0 );
        sprintf '%d/%.3f', $written ? 1 : 0, $elapsed }
    elsif ( $cell eq 'winredirect' ) {
        require Cwd;
        my $base = "$ENV{FAKE618_OUT}.fixture";
        mkdir $base or die $!;
        my $root = File::Spec->catdir( $base, 'Windows' );
        my $system32 = File::Spec->catdir( $root, 'System32' );
        mkdir $root or die $!;
        mkdir $system32 or die $!;
        my $killer = File::Spec->catfile( $system32, 'taskkill.exe' );
        open my $exe, '>', $killer or die $!;
        print {$exe} "fake taskkill\n";
        close $exe or die $!;
        my $work = File::Spec->catdir( $base, 'windows-cwd' );
        mkdir $work or die $!;
        my $old_cwd = Cwd::getcwd();
        chdir $work or die $!;
        my $owned = fork();
        if ( !defined $owned ) {
            my $fork_error = $!;
            chdir $old_cwd or die "could not restore fixture cwd after fork failure: $!";
            die "owned Windows fixture fork failed: $fork_error";
        }
        if ( !$owned ) { sleep 20; exit 0 }
        local $ENV{SystemRoot} = $root;
        my $ended = eval {
            Developer::Dashboard::ProcessSupervision::_windows_end_bounded_tree($owned);
            1;
        };
        my $error = $@;
        _cleanup_owned_child($owned);
        my $stray = -e File::Spec->catfile( $work, '1' ) ? 1 : 0;
        chdir $old_cwd or die $!;
        die $error if !$ended;
        $stray }
    elsif ( $cell eq 'wsdeadline' ) {
        require IO::Socket::INET;
        require Developer::Dashboard::WebSocket;
        my $listener = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => 0,
            Listen => 5, ReuseAddr => 0,
        ) or die "listener setup failed: $!";
        my $port = $listener->sockport;
        *Developer::Dashboard::WebSocket::context = sub { 1 };
        *Developer::Dashboard::WebSocket::waitgroup = sub { 1 };
        my $companion_class = 'Local::Issue618DeadlineFailureCompanion';
        {
            no strict 'refs';
            *{ $companion_class . '::stop' } = sub {
                die "staged WebSocket companion stop failure\n";
            };
        }
        my $ws = bless {
            running => 1, companion => bless( {}, $companion_class ),
            listener => $listener,
            producer_map => { retained => { pid => 618001 } },
        }, 'Developer::Dashboard::WebSocket';
        my $died = eval { $ws->stop; 0 };
        $died = $@ ? 1 : $died;
        my $closed = !defined $ws->{listener};
        my $retained = exists $ws->{producer_map}{retained};
        my $rebound = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1', LocalPort => $port,
            Listen => 5, ReuseAddr => 0,
        );
        close $rebound if $rebound;
        sprintf '%d/%d/%d/%d', $died, $closed, $retained, $rebound ? 1 : 0 }
    elsif ( $cell eq 'restartstanding' ) {
        my ( @start_names, $start_calls );
        $rt->{config} = bless {
            collectors => [
                { name => 'alpha618', interval => 30 },
                { name => 'beta618',  interval => 30 },
            ],
        }, 'Fake618Config';
        *Developer::Dashboard::RuntimeManager::stop_web = sub { undef };
        *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
            my ( $self, %args ) = @_;
            return (
                { name => 'alpha618', pid => 618001, status => 'left standing' },
                { name => 'beta618', pid => undef, status => 'stopped' },
            ) if $args{structured};
            return ('beta618');
        };
        *Developer::Dashboard::RuntimeManager::start_collectors = sub {
            my ( $self, %args ) = @_;
            $start_calls++;
            @start_names = @{ $args{names} || [] };
            return map { { name => $_, pid => 618002 } } @start_names;
        };
        *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub { 618003 };
        my $result = $rt->restart_all;
        my $standing = $result->{standing_collectors} || [];
        my ($alpha) = grep { ($_->{name} || '') eq 'alpha618' } @$standing;
        sprintf '%d/%s/%d/%d/%s', $start_calls || 0,
          join(',', @start_names), scalar(@$standing),
          $alpha && ($alpha->{status} || '') eq 'left standing' ? 1 : 0,
          $result->{web_status} || '' }
    elsif ( $cell eq 'restarttargetstanding' ) {
        *Developer::Dashboard::RuntimeManager::restart_all = sub {
            return {
                stopped => { collectors => ['beta618'] },
                collectors => [ { name => 'beta618', pid => 618002 } ],
                standing_collectors => [
                    {
                        name => 'alpha618', pid => 618001,
                        status => 'left standing', details => 'alpha still live',
                    },
                ],
                web_pid => 618003,
                web_status => 'restarted',
            };
        };
        my $result = $rt->restart_target( scope => 'all' );
        join ',', map { $_->{name} . ':' . ( $_->{status} =~ s/ /_/gr ) }
          @{ $result->{collectors} || [] };
    }
    elsif ( $cell eq 'supervisorstanding' ) {
        *Developer::Dashboard::RuntimeManager::stop_web = sub { undef };
        *Developer::Dashboard::RuntimeManager::_progress_emit = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_collector_stop_targets = sub {
            return ({ name => 'beta618', pid => undef });
        };
        *Developer::Dashboard::RuntimeManager::_collector_supervisor_running = sub { 618900 };
        *Developer::Dashboard::RuntimeManager::_stop_collector_supervisor = sub {
            return { pid => 618900, status => 'left standing',
                details => 'forced failed supervisor stop' };
        };
        *Developer::Dashboard::CollectorRunner::stop_loop = sub { undef };
        $rt->{runner} = $cr;
        $rt->{collectors} = bless { marked => 0 }, 'Fake618Store';
        my $result = $rt->stop_all;
        my $items = $result->{collector_results} || [];
        my ($supervisor) = grep { ($_->{name} || '') eq 'collector-supervisor' } @$items;
        my ($beta) = grep { ($_->{name} || '') eq 'beta618' } @$items;
        sprintf '%d/%d/%d/%s', scalar(@{ $result->{collectors} || [] }),
          scalar(@$items), $supervisor && ($supervisor->{status} || '') eq 'left standing' ? 1 : 0,
          $beta ? ($beta->{status} || '') : 'missing' }
    elsif ( $cell eq 'coltree' ) {
        # The real Windows worker tree road, identity gate
        # and all: only the surroundings are staged. The
        # filtered per-pid CIM identity and taskkill answer
        # fast; the unfiltered tree listing is the one call
        # the fake can hang, told apart by its own argv.
        *Developer::Dashboard::CollectorRunner::is_windows = sub { 1 };
        *Developer::Dashboard::CollectorRunner::_powershell_command =
          sub { $fake };
        *Developer::Dashboard::CollectorRunner::_read_process_env_marker =
          sub { undef };
        *Developer::Dashboard::CollectorRunner::_signal_proof_holds =
          $real_col_proof;
        $cr->{paths} = bless {}, 'Fake618Store';
        my $v = eval { $cr->_taskkill_verified_worker( 618001,
            { ticks => '123456' }, { name => 'x618', loop_pid => 618000 } ) };
        my $died = $@; push @warnings, $died if $died;
        $died ? 'die' : sprintf '%d/%s/%s', $v->{root_refused} ? 1 : 0,
          join( ',', @{ $v->{refused} } ) || '-',
          join( ',', @{ $v->{proven} } ) || '-' }
    elsif ( $cell eq 'lsofscan' || $cell eq 'lsofcount' ) {
        # The real lsof road in the port judgement: ss
        # absent, procfs giving nobody, so lsof's own exit
        # is the whole evidence.
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        *Developer::Dashboard::RuntimeManager::command_in_path =
          sub { $_[0] eq 'ss' ? undef : 1 };
        *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_proc =
          sub { () };
        $cell eq 'lsofcount'
          ? scalar $rt->_listener_pids_for_port(61987)
          : ( $rt->_wait_for_port_release(61987) ? 1 : 0 ) }
    elsif ( $cell eq 'netcount' ) {
        *Developer::Dashboard::RuntimeManager::_port_accepting_connections =
          sub { 1 };
        scalar $rt->_listener_pids_for_port(61987) }
    elsif ( $cell eq 'ssscan' || $cell eq 'lsofproc' ) {
        # ss standing but failing, and lsof absent: the
        # fallback roads are staged, never the judgement.
        # ssscan's proc road gives nobody, so only ss's own
        # shape can refuse; lsofproc's proc road answers a
        # holder, so dying over an absent lsof is seen.
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        if ( $cell eq 'lsofproc' ) {
            *Developer::Dashboard::RuntimeManager::command_in_path =
              sub { $_[0] eq 'ss' ? undef : 1 };
            *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_proc =
              sub { (618001) };
            my @pids = $rt->_listener_pids_for_port(61987);
            scalar @pids
        }
        else {
            *Developer::Dashboard::RuntimeManager::_listener_pids_for_port_via_proc =
              sub { () };
            $rt->_wait_for_port_release(61987) ? 1 : 0
        } }
    elsif ( $cell =~ /\Aajaxweb(gone|unknown|unproven|proven|dead|recycled|notoken|tokenexact|recycledchild|recycledstrangerchild|windeadchild|windeadnochild|wingracechild|wingracerecycled|winoldstranger|winslowkill|winslowkillnochild|winemptycim|wingracenochild)\z/ ) {
        # The real recorded-ajax cash-out inside the real
        # stop_web, both branches; only the surroundings
        # are staged, as in the direct-entry cells. The
        # record is a real file and web cleanup a witness,
        # so a stop that destroys either over an unknown
        # or unproven ajax verdict is seen doing it.
        my $shape = $1;
        my $dir = $ENV{FAKE618_OUT}; $dir =~ s{[/\\][^/\\]+\z}{};
        my $record = "$dir/ajax618.json";
        open my $rf, '>', $record or die $!;
        print {$rf} '{"pid":618001}'; close $rf;
        my $cleaned = 0;
        my $signalled = 0;
        my $child_live = $shape =~ /nochild\z/ ? 0 : 1;
        my $dying;
        my $state_file = "$dir/state618";
        my $read_state = sub {
            open my $sf, '<', $state_file or return '';
            local $/; my $v = <$sf>; close $sf; $v || '' };
        my $write_state = sub {
            open my $sf, '>', $state_file or die $!;
            print {$sf} $_[0]; close $sf };
        my $child_signalled = 0;
        if ( $shape eq 'gone' || $shape eq 'unknown' || $shape eq 'dead' ) {
            $setup_web->();
            *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
              sub { undef } if $shape eq 'unknown';
            if ( $shape eq 'dead' ) {
                # The real listing road on a host with no
                # procfs, not a staged undef: a census that
                # learns to answer there and a dead-pid check
                # are judged alike, by the verdict alone.
                *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
                  $real_proc_rows;
                *Developer::Dashboard::RuntimeManager::_procfs_available =
                  sub { 0 };
                *Developer::Dashboard::RuntimeManager::_pid_is_running =
                  sub { 0 };
            }
            *Developer::Dashboard::RuntimeManager::_ajax_record_targets =
              sub { [] };
            *Developer::Dashboard::RuntimeManager::_ajax_record_roots =
              sub { {} };
            *Developer::Dashboard::RuntimeManager::_write_ajax_spawn_record =
              sub { 1 };
            *Developer::Dashboard::RuntimeManager::_signal_ajax_record =
              sub { 1 };
            *Developer::Dashboard::RuntimeManager::_ajax_record_anything_standing =
              sub { 0 };
            *Developer::Dashboard::RuntimeManager::_admit_ajax_records_published_since =
              sub { ( [], undef, 0 ) };
        }
        else {
            *Developer::Dashboard::RuntimeManager::_progress_emit = sub { 1 };
            *Developer::Dashboard::RuntimeManager::_stop_websocket_companion = sub { 1 };
            *Developer::Dashboard::RuntimeManager::web_state = sub { {} };
            *Developer::Dashboard::RuntimeManager::_configured_web_port = sub { 61987 };
            *Developer::Dashboard::RuntimeManager::running_web = sub { undef };
            *Developer::Dashboard::RuntimeManager::_listener_pids_from_state = sub { () };
            *Developer::Dashboard::RuntimeManager::_proven_own_pids = sub { {} };
            *Developer::Dashboard::RuntimeManager::_listener_pids_for_port = sub { () };
            *Developer::Dashboard::RuntimeManager::_ps_processes = sub { () };
            *Developer::Dashboard::RuntimeManager::_managed_ajax_processes = sub { () };
            *Developer::Dashboard::RuntimeManager::_find_legacy_web_processes = sub { () };
            *Developer::Dashboard::RuntimeManager::_identity_snapshot = sub { {} };
            *Developer::Dashboard::RuntimeManager::_identity_unchanged = sub { () };
            *Developer::Dashboard::RuntimeManager::_checked_proof = sub { {} };
            *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { 0.01 };
            *Developer::Dashboard::RuntimeManager::_wait_for_port_release = sub { 1 };
            *Developer::Dashboard::RuntimeManager::_wait_for_windows_proven_port_release = sub { 1 };
            *Developer::Dashboard::RuntimeManager::_reap_child_processes = sub { 1 };
            my $live = $shape =~ /\Awindead/ ? 0 : 1;
            *Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
                if ( defined $_[1] && $_[1] == 618001 && defined $dying ) {
                    # The slow KILL: still running for one
                    # more probe, dead from the next, and
                    # the shared state tells the fake CIM
                    # the same truth the probe just read.
                    if ( $dying > 0 ) { $dying--; return 1 }
                    $live = 0; $write_state->('dead'); return 0;
                }
                return $read_state->() eq 'gone' ? 0 : $live
                  if defined $_[1] && $_[1] == 618001;
                return $child_live if defined $_[1] && $_[1] == 618002;
                0 };
            my $send = sub {
                if ( grep { defined $_ && !ref $_ && $_ eq '618001' } @_ ) {
                    $signalled++;
                    if ( $shape =~ /\Awinslowkill/ ) {
                        # TERM leaves it standing through the
                        # grace; the KILL fells it slowly,
                        # after one further liveness probe.
                        $dying = 1
                          if grep { defined $_ && !ref $_ && $_ eq 'KILL' } @_;
                    }
                    elsif ( $shape =~ /\A(?:wingracechild|wingracenochild|winemptycim)\z/ ) {
                        $live = 0; $write_state->('dead');
                    }
                    elsif ( $shape eq 'wingracerecycled' ) {
                        # The worker ends on the TERM and a
                        # stranger takes the pid inside the
                        # grace; the pid stays running until
                        # the fake listing flips it gone.
                        $write_state->('stranger')
                          if $read_state->() eq '';
                    }
                    else { $live = 0 }
                }
                if ( grep { defined $_ && !ref $_ && $_ eq '618002' } @_ ) {
                    $child_signalled++; $child_live = 0;
                    open my $cf, '>', "$state_file.childgone"
                      or die $!; close $cf;
                }
                1 };
            *Developer::Dashboard::RuntimeManager::_gated_signal = $send;
            *Developer::Dashboard::RuntimeManager::_gated_kill   = $send;
            *Developer::Dashboard::RuntimeManager::_send_signal  = $send;
            if ( $shape eq 'proven' || $shape eq 'unproven' ) {
                *Developer::Dashboard::RuntimeManager::_record_proves_pid =
                  sub { $shape eq 'proven' ? 1 : 0 };
                # This is a simulated Windows cell on POSIX too. Keep the
                # host's real procfs census out of the Windows proof seam;
                # Windows falls through to the staged process-table answer.
                *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
                  sub { undef };
            }
            else {
                # The real record proof: no procfs, as Windows
                # stands, so the holder's token is the CIM
                # row the fake answers - readable and
                # different, listed with no token, or exact.
                *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
                  sub { undef };
            }
        }
        *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees =
          $real_ajax;
        *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records =
          sub { ( { pid => 618001, file => $record, pgid => 618001,
                    starttime => '123456', startticks => '123456',
                    stored_pairs => [] } ) };
        *Developer::Dashboard::RuntimeManager::_cleanup_web_files =
          sub { $cleaned = 1; 1 };
        my $v = eval { $rt->stop_web };
        my $died = $@; push @warnings, $died if $died;
        my $out = sprintf '%s/%d/%d',
          $died ? 'die' : !defined $v ? 'undef' : $v,
          -f $record ? 1 : 0, $cleaned;
        $shape =~ /\A(?:recycled(?:child|strangerchild)|win\w+)\z/
          ? "$out/$signalled/$child_signalled/$child_live"
          : $shape =~ /\A(?:recycled|notoken|tokenexact)\z/
          ? "$out/$signalled" : $out }
    elsif ( $cell =~ /\Aajaxgroup(standing|gone|pgidone|pgidthird)\z/ ) {
        # A real process group, not a staged listing: the
        # leader setsid's, spawns the child and exits, so the
        # recorded pid is truly dead and (standing) a live
        # child truly stands in its group, or (gone) the
        # whole group is truly gone. No procfs, as macOS
        # stands; the real listing road, the real liveness
        # probe, the real cash-out inside the real stop_web,
        # and a truthful ps beside them (mode realps), so a
        # group probe and a ps census are judged alike.
        # Nothing inside the cash-out is staged. The poll
        # interval is wide so a census road's escalation
        # window is seconds, not hundreds of listings.
        my $shape = $1;
        require POSIX;
        my $dir = $ENV{FAKE618_OUT}; $dir =~ s{[/\\][^/\\]+\z}{};
        my $record = "$dir/ajax618.json";
        open my $rf, '>', $record or die $!;
        print {$rf} '{"pid":0}'; close $rf;
        my $childfile = "$dir/child618.pid";
        unlink $childfile;
        my $leader = $spawn618->(
            $shape eq 'gone' ? 'leader-exit' : 'leader-sleep',
            $childfile );
        waitpid( $leader, 0 );
        open my $cfh, '<', $childfile
          or die "leader staging wrote no child file: $!";
        my $child = <$cfh>; close $cfh; $child =~ s/\D//g;
        my $child_start = $child
          ? Developer::Dashboard::PageRuntime::_saved_ajax_start_token($child)
          : undef;
        if ( $shape eq 'gone' ) {
            # The spawned child exits after its own perl
            # startup, so the staging wait covers a cold
            # one; the premise below still demands the
            # group truly gone, exact.
            my $until = time() + 10;
            sleep 0.05 while kill( 0, -$leader ) && time() < $until;
        }
        my $third;
        if ( $shape eq 'pgidthird' ) {
            # A real third group, truly dead: its leader
            # setsid's and exits with nobody in it, so the
            # corrupt field names a group that answers
            # nobody, never the orphan's own.
            $third = $spawn618->('session-exit');
            waitpid( $third, 0 );
            my $until = time() + 10;
            sleep 0.05 while kill( 0, -$third ) && time() < $until;
        }
        my $premise =
            $shape ne 'gone'
          ? ( $child && kill( 0, $child ) && getpgrp($child) == $leader
              && !kill( 0, $leader ) && kill( 0, -$leader )
              && ( $shape ne 'pgidthird'
                || ( $third && $third != $leader && !kill( 0, -$third ) ) )
            ) ? 1 : 0
          : ( $child && !kill( 0, $leader ) && !kill( 0, -$leader ) ) ? 1 : 0;
        $setup_web->();
        *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
          $real_proc_rows;
        *Developer::Dashboard::RuntimeManager::_procfs_available = sub { 0 };
        *Developer::Dashboard::RuntimeManager::_pid_is_running =
          $real_pid_running;
        # Its one-directional XS veto only: doubt answers
        # false by its own contract, and the native bundle
        # stands in blib, not this checkout. The probe
        # around it stays the real one.
        *Developer::Dashboard::ProcessSupervision::_process_has_exited =
          sub { 0 };
        *Developer::Dashboard::RuntimeManager::_runtime_poll_interval =
          sub { 1 };
        *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees =
          $real_ajax;
        if ( $shape eq 'pgidone' || $shape eq 'pgidthird' ) {
            # Through the real record reader, not a staged
            # hash: a reader that normalises a corrupt
            # pgid of 1 to the pid and a cash-out that
            # refuses it are judged alike, by the verdict
            # over the real orphan group.
            require File::Path;
            File::Path::make_path("$dir/records618$shape");
            $record = "$dir/records618$shape/$leader.record";
            open my $pf, '>', $record or die $!;
            print {$pf} "pid=$leader\npgid="
              . ( $shape eq 'pgidone' ? 1 : $third ) . "\nstarttime=1\n";
            close $pf;
            $rt->{files} =
              bless { dir => "$dir/records618$shape" }, 'Fake618Store';
        }
        else {
            *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records =
              sub { ( { pid => $leader, file => $record, pgid => $leader,
                        starttime => '1', stored_pairs => [] } ) };
        }
        my $cleaned = 0;
        *Developer::Dashboard::RuntimeManager::_cleanup_web_files =
          sub { $cleaned = 1; 1 };
        my $v = eval { $rt->stop_web };
        my $died = $@; push @warnings, $died if $died;
        my $child_alive = ( $child && kill( 0, $child ) ) ? 1 : 0;
        _cleanup_captured_process( $child, $child_start ) if $child;
        sprintf '%s/%d/%d/%d/%d',
          $died ? 'die' : !defined $v ? 'undef' : $v,
          -f $record ? 1 : 0, $cleaned, $child_alive, $premise }

    elsif ( $cell =~ /\Aajaxcensus(lost|back|control|dead|persist|clear|gone|orphan|admit|successor)\z/ ) {
        # Q 4990805679, staged not assumed: the recorded
        # census answers 0 on no listing and its caller
        # discards it. A real recorded worker stands live at
        # the census with a real out-of-group child (own
        # session, no marker), and dies during the stop, at
        # the first sweep seam after the census - the
        # ordinary sweep death, timed deterministically, no
        # verdict staged. lost: no listing through census
        # and cash-out. back: listing lost at the census,
        # the real listing again from the sweep on. control:
        # the real listing throughout, so the census retains
        # the child and the cash-out must deal with it. dead:
        # the boundary - worker already dead at the census,
        # nothing retained, no listing ever, which no fix
        # may leave unclean for ever. The real census, real
        # cash-out, real stop_web, real proof gate; only the
        # serve surroundings and the listing's availability
        # are staged, and the record carries the worker's
        # real start token read before the stop.
        my $shape = $1;
        require POSIX;
        my $dir = $ENV{FAKE618_OUT}; $dir =~ s{[/\\][^/\\]+\z}{};
        my $record = "$dir/ajax618census$shape.json";
        open my $rf, '>', $record or die $!;
        print {$rf} '{"pid":0}'; close $rf;
        my $childfile = "$dir/child618census$shape.pid";
        unlink $childfile;
        my ( $worker, $child );
        if ( $shape eq 'dead' ) {
            $worker = $spawn618->('session-exit');
            waitpid( $worker, 0 );
            $child = 0;
        }
        else {
            $worker = $spawn618->( $shape =~ /\A(?:orphan|admit)\z/ ? 'worker-orphan' : 'worker-outgroup', $childfile );
            my $until = time() + 10;
            sleep 0.05 while !-s $childfile && time() < $until;
            open my $cfh, '<', $childfile
              or die "worker staging wrote no child file: $!";
            $child = <$cfh>; close $cfh; $child =~ s/\D//g;
        }
        my $child_start = $child
          ? Developer::Dashboard::PageRuntime::_saved_ajax_start_token($child)
          : undef;
        # The worker's real token, where a listing exists to
        # read it from; a no-procfs leg carries a plain one,
        # as its records do, and only lost/dead run there.
        my $rows0 = eval { $rt->$real_proc_rows };
        my ($wrow) = $rows0 ? grep { $_->{pid} == $worker } @$rows0 : ();
        my $premise =
            $shape eq 'dead'
          ? ( !kill( 0, $worker ) && !kill( 0, -$worker ) ) ? 1 : 0
          : ( $child && kill( 0, $worker ) && kill( 0, $child )
              && getpgrp($worker) == $worker
              && getpgrp($child) == $child
              && ( $shape eq 'lost' || $wrow )
              && ( $shape !~ /\A(?:orphan|admit)\z/
                   || grep { $_->{pid} == $child && $_->{ppid} != $worker } @{ $rows0 || [] } ) ) ? 1 : 0;
        $setup_web->();
        *Developer::Dashboard::RuntimeManager::_census_recorded_ajax_trees =
          $real_census618;
        *Developer::Dashboard::RuntimeManager::_checked_proof =
          $real_checked618;
        *Developer::Dashboard::RuntimeManager::_pid_is_running =
          $real_pid_running;
        *Developer::Dashboard::ProcessSupervision::_process_has_exited =
          sub { 0 };
        *Developer::Dashboard::RuntimeManager::_runtime_poll_interval =
          sub { 0.2 };
        *Developer::Dashboard::RuntimeManager::_terminate_recorded_ajax_trees =
          $real_ajax;
        my $listing = $shape =~ /\A(?:control|admit)\z/ ? 1 : 0;
        *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
            return undef if !$listing;
            my $self = shift;
            return $self->$real_proc_rows(@_);
        };
        my $swept = 0;
        *Developer::Dashboard::RuntimeManager::_managed_ajax_processes =
          sub {
            if ( !$swept++ && $shape ne 'dead' && $shape ne 'clear' && $shape ne 'orphan' && $shape ne 'admit' ) {
                _cleanup_owned_child($worker);
                $listing = 1 if $shape eq 'back';
            }
            return ();
          };
        # Through the real record file and reader: the
        # census writes its retained pairs there and the
        # cash-out re-reads them, so a staged hash answering
        # fresh every call would lose the pairs itself and
        # red an innocent control.
        require File::Path;
        File::Path::make_path("$dir/records618census$shape");
        $record = "$dir/records618census$shape/$worker.record";
        open my $pf, '>', $record or die $!;
        print {$pf} "pid=$worker\npgid=$worker\nstarttime="
          . ( $wrow ? $wrow->{started} : 1 ) . "\n";
        print {$pf} "startticks=$wrow->{ticks}\n"
          if $wrow && defined $wrow->{ticks};
        print {$pf} "census_unjudged=1\n" if $shape eq 'admit';
        close $pf;
        $rt->{files} =
          bless { dir => "$dir/records618census$shape" }, 'Fake618Store';
        my $cleaned = 0;
        *Developer::Dashboard::RuntimeManager::_cleanup_web_files =
          sub { $cleaned = 1; 1 };
        my ( $v, $died, $extra ) = ( undef, undef, 1 );
        my ( $new_worker, $new_record );
        if ( $shape eq 'admit' ) {
            # Third clear site: a latched live record admitted
            # inside the stop window. The real admit, then the
            # real cash-out; census and entry never see it first.
            my ($admitted) = $rt->_admit_ajax_records_published_since( {}, getpgrp(0) );
            $extra = ( $admitted && @$admitted == 1
                && $admitted->[0]{census_unjudged} ) ? 1 : 0;
            my $until = time() + 10;
            sleep 0.05 while kill( 0, $worker ) && waitpid( $worker, 1 ) == 0 && time() < $until;
            waitpid( $worker, 1 );
            @warnings = ();
            $v = eval { $rt->_terminate_recorded_ajax_trees ? undef : 0 };
            $died = $@; push @warnings, $died if $died;
        }
        else {
            $v = eval { $rt->stop_web };
            $died = $@; push @warnings, $died if $died;
        }
        if ( $shape =~ /\A(?:persist|clear|gone|orphan|successor)\z/ ) {
            # Same object, in-memory latch deleted: only the
            # record on disk can carry it (no fresh-process
            # claim). Listing back. Warnings isolated so the
            # second stop must be loud itself.
            delete $rt->{_ajax_census_unjudged};
            $listing = 1; $cleaned = 0; @warnings = ();
            if ( $shape eq 'gone' ) {
                _cleanup_captured_process( $child, $child_start );
                my $until = time() + 10;
                sleep 0.05 while kill( 0, $child ) && time() < $until;
            }
            if ( $shape eq 'successor' ) {
                $new_worker = $spawn618->('session-sleep');
                my $rows1 = $rt->$real_proc_rows;
                my ($nrow) = grep { $_->{pid} == $new_worker } @{ $rows1 || [] };
                $new_record = "$dir/records618census$shape/$new_worker.record";
                open my $nf, '>', $new_record or die $!;
                print {$nf} "pid=$new_worker\npgid=$new_worker\nstarttime="
                  . ( $nrow ? $nrow->{started} : 1 ) . "\n";
                print {$nf} "startticks=$nrow->{ticks}\n"
                  if $nrow && defined $nrow->{ticks};
                close $nf;
                $extra = $nrow ? 1 : 0;
            }
            $v = eval { $rt->stop_web };
            $died = $@; push @warnings, $died if $died;
            if ( $shape eq 'successor' ) {
                waitpid( $new_worker, 1 );
                $extra = ( $extra && !-f $new_record && !kill( 0, $new_worker ) ) ? 1 : 0;
            }
        }
        my $loud = ( grep { /\b$worker\b/ && /census unjudged|unjudged.*refus|refusing clean/i } @warnings ) ? 1 : 0;
        waitpid( $worker, 1 );    # reap a felled zombie
        my $child_alive = ( $child && kill( 0, $child ) ) ? 1 : 0;
        my $worker_alive = kill( 0, $worker ) ? 1 : 0;
        _cleanup_captured_process( $child, $child_start ) if $child;
        _cleanup_owned_child($worker);
        sprintf '%s/%d/%d/%d/%d/%d/%d/%d',
          $died ? 'die' : !defined $v ? 'undef' : $v,
          -f $record ? 1 : 0, $cleaned, $child_alive, $premise,
          $worker_alive, $loud, $extra }
    elsif ( $cell =~ /\Aport(noroad|procempty|inode|inodepid|inodeclosed|inodereplaced|inodereplacedpid|inodelost)\z/ ) {
        # The real lsof and proc roads: ss absent, lsof
        # absent by its 127 Cant exec shape, and the proc
        # tables staged only through their own seams - no
        # table at all, a table standing with nobody on the
        # port, a listening inode no fd attributes, or that
        # inode attributed to a holder by a real fd symlink.
        my $shape = $1;
        my $dir = $ENV{FAKE618_OUT}; $dir =~ s{[/\\][^/\\]+\z}{};
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        *Developer::Dashboard::RuntimeManager::command_in_path =
          sub { $_[0] eq 'ss' ? undef : 1 };
        *Developer::Dashboard::RuntimeManager::_procfs_available =
          sub { $shape eq 'noroad' ? 0 : 1 };
        my $table = "$dir/tcp618";
        if ( $shape ne 'noroad' ) {
            open my $tf, '>', $table or die $!;
            print {$tf} "  sl  local_address rem_address   st tx_queue "
              . "rx_queue tr tm->when retrnsmt   uid  timeout inode\n";
            print {$tf} "   0: 0100007F:F223 00000000:0000 0A "
              . "00000000:00000000 00:00000000 00000000  1000        0 "
              . "618999 1 0000000000000000 100 0 0 10 0\n"
              if $shape =~ /\Ainode/;
            close $tf;
        }
        *Developer::Dashboard::RuntimeManager::_listener_socket_table_paths =
          sub { $shape eq 'noroad' ? ( "$dir/no-tcp618", "$dir/no-tcp6-618" )
                  : ($table) };
        my @fds;
        if ( $shape =~ /\Ainode(?:pid|replacedpid|lost)\z/ ) {
            require File::Path;
            File::Path::make_path("$dir/proc618/618001/fd");
            unlink "$dir/proc618/618001/fd/3";
            symlink( $shape eq 'inodereplacedpid'
                  ? 'socket:[619000]' : 'socket:[618999]',
                "$dir/proc618/618001/fd/3" )
              or die "symlink: $!";
            @fds = ("$dir/proc618/618001/fd/3");
        }
        my $fd_scans = 0;
        *Developer::Dashboard::RuntimeManager::_process_fd_paths = sub {
            $fd_scans++;
            if ( $shape eq 'inodeclosed' ) {
                # The listener closes during the fd scan
                # itself: the table that named its inode a
                # moment ago names nobody now, and no fd
                # ever attributes it.
                open my $tf, '>', $table or die $!;
                print {$tf} "  sl  local_address rem_address   st\n";
                close $tf;
            }
            elsif ( $shape =~ /\Ainodereplaced/ && $fd_scans == 1 ) {
                # The listener is replaced during the fd
                # scan: inode 618999 closes and a new
                # listener, inode 619000, stands on the
                # same port in every table from here on.
                open my $tf, '>', $table or die $!;
                print {$tf} "  sl  local_address rem_address   st\n";
                print {$tf} "   0: 0100007F:F223 00000000:0000 0A "
                  . "00000000:00000000 00:00000000 00000000  1000        0 "
                  . "619000 1 0000000000000000 100 0 0 10 0\n";
                close $tf;
            }
            elsif ( $shape eq 'inodelost' && $fd_scans > 1 ) {
                # Attribution lost between the scans: the
                # fd the first scan read is gone (its
                # holder ended, the socket standing on in
                # hands no fd here names), the table's
                # listening inode standing unchanged.
                return ();
            }
            @fds };
        $shape =~ /\Ainode(?:pid|replacedpid)\z/
          ? scalar $rt->_listener_pids_for_port(61987)
          : ( $rt->_wait_for_port_release(61987) ? 1 : 0 ) }
    elsif ( $cell =~ /\Acolkill(clean|plain)?\z/ ) {
        # The real stop_collectors loop over two real
        # stop_loop calls. Only the surroundings are staged,
        # as in collectorloop: alpha618 stands through its
        # TERM and its KILL, so stop_loop itself dies "did
        # not stop after TERM and KILL" (CollectorRunner),
        # and beta618, second in the list, ends on its TERM.
        # Signals are witnessed to the log file as they are
        # sent, so an attempt is evidence even where the
        # call then dies. The confirmation after a clean
        # stop is the real one over a dead pid.
        my $shape = $1 || '';
        my %pids = ( alpha618 => 618001, beta618 => 618002 );
        my %live = ( 618001 => 1, 618002 => 1 );
        my @sent;
        my $witness = sub {
            push @sent, $_[0];
            open my $lf, '>>', $ENV{FAKE618_LOG} or die $!;
            print {$lf} "$_[0]\n"; close $lf;
        };
        *Developer::Dashboard::CollectorRunner::is_windows = sub { 0 };
        *Developer::Dashboard::CollectorRunner::_pid_is_running =
          sub { $live{ $_[1] } ? 1 : 0 };
        *Developer::Dashboard::CollectorRunner::_signal_proven = sub {
            my ( undef, $signal, $pid ) = @_;
            $witness->("signal $signal $pid");
            $live{$pid} = 0
              if $shape eq 'clean' || $pid == 618002;
            1 };
        *Developer::Dashboard::CollectorRunner::_loop_start_token =
          sub { { ticks => 123 } };
        *Developer::Dashboard::CollectorRunner::_generation_at_kill =
          sub { 'exact' };
        *Developer::Dashboard::CollectorRunner::_reap_child_process =
          sub { 0 };
        *Developer::Dashboard::CollectorRunner::_pidfile =
          sub { "/nonexistent618/$_[1].pid" };
        *Developer::Dashboard::CollectorRunner::_statefile =
          sub { "/nonexistent618/$_[1].json" };
        *Developer::Dashboard::CollectorRunner::_find_running_loop =
          sub { $pids{ $_[1] } };
        *Developer::Dashboard::CollectorRunner::_state_active_worker_pids =
          sub { () };
        *Developer::Dashboard::CollectorRunner::_same_pid_namespace =
          sub { 1 };
        *Developer::Dashboard::CollectorRunner::_is_managed_loop =
          sub { 1 };
        *Developer::Dashboard::CollectorRunner::_census_group_members =
          $answered_census;
        *Developer::Dashboard::CollectorRunner::_kill_proven_group_members =
          $kill_from_census;
        *Developer::Dashboard::CollectorRunner::_terminate_loop_workers =
          sub { 1 };
        *Developer::Dashboard::CollectorRunner::_state_recorded_at =
          sub { undef };
        *Developer::Dashboard::CollectorRunner::_cleanup_loop_files =
          sub { 1 };
        $cr->{paths}      = bless {}, 'Fake618Store';
        $cr->{collectors} = bless { marked => 0 }, 'Fake618Store';
        $rt->{runner}     = $cr;
        *Developer::Dashboard::RuntimeManager::_progress_emit = sub { 1 };
        *Developer::Dashboard::RuntimeManager::_collector_stop_targets =
          sub { ( { name => 'alpha618', pid => 618001 },
                  { name => 'beta618',  pid => 618002 } ) };
        *Developer::Dashboard::RuntimeManager::_stop_collector_supervisor =
          sub { 1 };
        *Developer::Dashboard::RuntimeManager::_pid_is_running =
          sub { $live{ $_[1] } ? 1 : 0 };
        *Developer::Dashboard::RuntimeManager::_runtime_marker_judgement =
          sub { undef };
        *Developer::Dashboard::RuntimeManager::_collector_pid_proven =
          sub { 0 };
        *Developer::Dashboard::RuntimeManager::_same_pid_namespace =
          sub { 1 };
        my @ret;
        my $ok = eval {
            @ret = $shape eq 'plain' ? $rt->stop_collectors
              : $rt->stop_collectors( structured => 1 );
            1 };
        my $died = $ok ? '' : ( $@ || 'unknown' );
        push @warnings, $died if $died;
        # Judged by claim, not by shape: a survivor omitted
        # from the stopped answer with a warning naming it,
        # and a structured entry whose status is not stopped,
        # are both truthful; its name among the stopped, or
        # a stopped status, never is.
        my ( $alpha_claimed, $beta_stopped, $alpha_entry ) = ( 0, 0, 0 );
        for my $entry (@ret) {
            if ( ref $entry eq 'HASH' ) {
                my $stopped = ( $entry->{status} // '' ) eq 'stopped';
                $alpha_claimed = 1
                  if ( $entry->{name} // '' ) eq 'alpha618' && $stopped;
                $alpha_entry = 1
                  if ( $entry->{name} // '' ) eq 'alpha618' && !$stopped;
                $beta_stopped = 1
                  if ( $entry->{name} // '' ) eq 'beta618' && $stopped;
            }
            elsif ( defined $entry ) {
                $alpha_claimed = 1 if $entry eq 'alpha618';
                $beta_stopped  = 1 if $entry eq 'beta618';
            }
        }
        my $alpha_named = $alpha_entry
          || grep { /alpha618/ && $_ ne $died } @warnings;
        sprintf '%s/%d/%d/%d/%d/%d/%d',
          $died ? 'die' : 'ok',
          ( grep { $_ eq 'signal TERM 618002' } @sent ) ? 1 : 0,
          $alpha_claimed, $beta_stopped, $alpha_named ? 1 : 0,
          $live{618001} ? 1 : 0, $live{618002} ? 0 : 1 }
    elsif ( $cell =~ /\Awswedged(clean)?\z/ ) {
        # WebSocket now delegates serving teardown to its owned
        # companion process. Keep the real WebSocket::stop and
        # RuntimeManager::stop_web path, with only the companion
        # controller stubbed: a clean controller stop succeeds,
        # while a wedged one waits only to the inherited shared
        # deadline and then fails. This pins that stop_web
        # returns within its ceiling and retains the server when
        # the companion did not prove teardown.
        my $clean = $1 ? 1 : 0;
        my %wg = ( w618 => 1 );
        my $witness = sub {
            open my $lf, '>>', $ENV{FAKE618_LOG} or die $!;
            print {$lf} "$_[0]\n"; close $lf;
        };
        no strict 'refs';
        my $pkg = 'Developer::Dashboard::GoRoutine';
        *{ $pkg . '::go' } = sub (&) { 1 };
        *{ $pkg . '::channel' } = sub { 1 };
        *{ $pkg . '::choose' }  = sub { -1 };
        *{ $pkg . '::spawn' }   = sub { 1 };
        *{ $pkg . '::process_exited' }    = sub { 0 };
        *{ $pkg . '::terminate_process' } = sub { 1 };
        *{ $pkg . '::wait_process' }      = sub { 1 };
        *{ $pkg . '::write_stdin' }       = sub { 1 };
        *{ $pkg . '::close_stdin' }       = sub { 1 };
        *{ $pkg . '::context' } = sub {
            my ( $verb, $name ) = @_;
            if ( $verb eq 'cancel' ) {
                $witness->("cancel $name");
            }
            1 };
        *{ $pkg . '::waitgroup' } = sub {
            my ( $verb, $name, $n ) = @_;
            $wg{$name} = 0 if !defined $wg{$name};
            if ( $verb eq 'add' ) {
                _poll618();
                $wg{$name} += defined $n ? $n : 1;
                $wg{$name} = 0 if !_standing618();
                return $wg{$name};
            }
            return --$wg{$name} if $verb eq 'done';
            if ( $verb eq 'wait' ) {
                $witness->("wait $name count=$wg{$name}");
                select undef, undef, undef, 0.005 while $wg{$name} > 0;
                return;
            }
            die "waitgroup() unknown verb '$verb'";
        };
        @{ $pkg . '::EXPORT_OK' } = qw(go channel choose context
          waitgroup spawn process_exited terminate_process
          wait_process write_stdin close_stdin);
        *{ $pkg . '::import' } = \&Exporter::import;
        use strict 'refs';
        $INC{'Developer/Dashboard/GoRoutine.pm'} = 1;
        require Developer::Dashboard::WebSocket;
        $setup_web->();
        *Developer::Dashboard::RuntimeManager::_stop_websocket_companion =
          $real_companion;
        my $companion_class = 'Local::Issue618StopBoundsCompanion';
        {
            no strict 'refs';
            *{ $companion_class . '::stop' } = sub {
                my ($companion) = @_;
                my $deadline =
                  $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE;
                $witness->('stop c618 deadline=' . ( defined $deadline ? 1 : 0 ));
                return 1 if $companion->{clean};
                if ( defined $ENV{FAKE618_DIES} ) {
                    my $dies_at = Time::HiRes::time() + $ENV{FAKE618_DIES};
                    while ( Time::HiRes::time() < $dies_at ) {
                        _poll618();
                        select undef, undef, undef, 0.05;
                    }
                    return 1;
                }
                while ( defined $deadline && Time::HiRes::time() < $deadline ) {
                    _poll618();
                    select undef, undef, undef, 0.005;
                }
                die "websocket companion stop reached the shared deadline\n";
            };
        }
        $rt->{websocket_server} = bless {
            running => 1, companion => bless( { clean => $clean }, $companion_class ),
            listener => undef, producer_map => {} },
          'Developer::Dashboard::WebSocket';
        my $v = eval { $rt->stop_web };
        my $died = $@; push @warnings, $died if $died;
        sprintf '%s/%d/%d',
          $died ? 'die' : !defined $v ? 'undef' : $v,
          $rt->{websocket_server} ? 1 : 0,
          $rt->{websocket_server} && $rt->{websocket_server}{companion} ? 1 : 0 }
    elsif ( $cell =~ /\Apspid(creation|coltitle|rttitle)\z/ ) {
        # The three real per-pid ps readers, procfs absent as
        # on macOS, nothing else staged: creation time and
        # both titles. The pid is 444444, the saved pid whose
        # creation read killed Jenkins 1281's macOS stop.
        my $reader = $1;
        *Developer::Dashboard::CollectorRunner::is_windows = sub { 0 };
        *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { undef };
        *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
        *Developer::Dashboard::RuntimeManager::_procfs_available = sub { 0 };
        local $ENV{PATH} = '/nonexistent618'
          if ( $ENV{FAKE618_MODE} || '' ) eq 'psmissing';
        my $v = eval {
            $reader eq 'creation'
              ? $cr->_process_creation_epoch_posix(444444)
              : $reader eq 'coltitle'
              ? $cr->_read_process_title(444444)
              : $rt->_read_process_title(444444)
        };
        my $died = $@; push @warnings, $died if $died;
        $died ? 'die'
          : !defined $v || $v eq '' ? 'undef'
          : $reader eq 'creation' ? ( $v =~ /\A\d+(?:\.\d+)?\z/ ? 'epoch' : 'bad' )
          : $v }
    elsif ( $cell =~ /\Aall618(cross|survivor)\z/ ) {
        # Ruth attack, slice A: the real stop_all, both real
        # phases, one preset deadline inherited exact. Named
        # seam, honestly: the web phase's charged work stands
        # at the companion seam as the real teardown-bound
        # loop over a pid that never goes (10 second natural
        # window; the web survivor verdict itself is judged
        # in winshutdown), and the collector phase is the
        # colkill staging whole - real stop_collectors, real
        # stop_loop, answered census with the group KILL read
        # off it, alpha618 standing through TERM and KILL,
        # beta618 ending on TERM. The web verdict is judged
        # in the composition too, never discarded: a teardown
        # pid still standing makes the companion seam die, as
        # the product companion dies when not proven stopped,
        # so stop_all must carry web_pid 0 in cross and undef
        # (clean, no named pid) in survivor. cross lets the
        # web wait eat
        # the whole budget, so the collector phase starts past
        # the deadline and may add no grace of its own;
        # survivor leaves the web instant, so the plain
        # stop_all answer over a standing collector is judged
        # on its own. Plain road: collectors names only who
        # stopped, so alpha omitted AND named in a warning is
        # truthful, alpha listed is a clean fleet that is not.
        my $shape = $1;
        my $real_teardown =
          \&Developer::Dashboard::RuntimeManager::_wait_for_web_teardown_bound;
        $setup_web->();
        my %pids = ( alpha618 => 618001, beta618 => 618002 );
        my %live = ( 618001 => 1, 618002 => 1, 618009 => 1 );
        my @sent;
        my $witness = sub {
            push @sent, $_[0];
            open my $lf, '>>', $ENV{FAKE618_LOG} or die $!;
            print {$lf} "$_[0]\n"; close $lf;
        };
        if ( $shape eq 'cross' ) {
            *Developer::Dashboard::RuntimeManager::_stop_websocket_companion =
              sub { $see->(); $witness->('webwait');
                    my $clean = $_[0]->$real_teardown(618009);
                    die "teardown pid 618009 still standing past the shared deadline\n"
                      if !$clean;
                    1 };
        }
        *Developer::Dashboard::CollectorRunner::is_windows = sub { 0 };
        *Developer::Dashboard::CollectorRunner::_pid_is_running =
          sub { $live{ $_[1] } ? 1 : 0 };
        *Developer::Dashboard::CollectorRunner::_signal_proven = sub {
            my ( undef, $signal, $pid ) = @_;
            $witness->("signal $signal $pid");
            $live{$pid} = 0 if $pid == 618002;
            1 };
        *Developer::Dashboard::CollectorRunner::_loop_start_token =
          sub { { ticks => 123 } };
        *Developer::Dashboard::CollectorRunner::_generation_at_kill =
          sub { 'exact' };
        *Developer::Dashboard::CollectorRunner::_reap_child_process =
          sub { 0 };
        *Developer::Dashboard::CollectorRunner::_pidfile =
          sub { "/nonexistent618/$_[1].pid" };
        *Developer::Dashboard::CollectorRunner::_statefile =
          sub { "/nonexistent618/$_[1].json" };
        *Developer::Dashboard::CollectorRunner::_find_running_loop =
          sub { $pids{ $_[1] } };
        *Developer::Dashboard::CollectorRunner::_state_active_worker_pids =
          sub { () };
        *Developer::Dashboard::CollectorRunner::_same_pid_namespace =
          sub { 1 };
        *Developer::Dashboard::CollectorRunner::_is_managed_loop =
          sub { 1 };
        *Developer::Dashboard::CollectorRunner::_census_group_members =
          $answered_census;
        *Developer::Dashboard::CollectorRunner::_kill_proven_group_members =
          $kill_from_census;
        *Developer::Dashboard::CollectorRunner::_terminate_loop_workers =
          sub { 1 };
        *Developer::Dashboard::CollectorRunner::_state_recorded_at =
          sub { undef };
        *Developer::Dashboard::CollectorRunner::_cleanup_loop_files =
          sub { 1 };
        $cr->{paths}      = bless {}, 'Fake618Store';
        $cr->{collectors} = bless { marked => 0 }, 'Fake618Store';
        $rt->{runner}     = $cr;
        *Developer::Dashboard::RuntimeManager::_collector_stop_targets =
          sub { $see->(); ( { name => 'alpha618', pid => 618001 },
                  { name => 'beta618',  pid => 618002 } ) };
        *Developer::Dashboard::RuntimeManager::_stop_collector_supervisor =
          sub { 1 };
        *Developer::Dashboard::RuntimeManager::_pid_is_running =
          sub { $live{ $_[1] } ? 1 : 0 };
        *Developer::Dashboard::RuntimeManager::_runtime_marker_judgement =
          sub { undef };
        *Developer::Dashboard::RuntimeManager::_collector_pid_proven =
          sub { 0 };
        *Developer::Dashboard::RuntimeManager::_same_pid_namespace =
          sub { 1 };
        my $preset = $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE;
        my $ret = eval { $rt->stop_all };
        my $died = $@ || '';
        push @warnings, $died if $died;
        my @cols = ( ref $ret eq 'HASH' && ref $ret->{collectors} eq 'ARRAY' )
          ? @{ $ret->{collectors} } : ();
        my $alpha_claimed = grep { defined $_ && !ref $_ && $_ eq 'alpha618' } @cols;
        my $beta_stopped  = grep { defined $_ && !ref $_ && $_ eq 'beta618' } @cols;
        my $alpha_named   = grep { /alpha618/ && /standing|did not stop|left/i } @warnings;
        my $same = ( @seen >= 2 && defined $preset
              && !grep { !defined $_ || $_ != $preset } @seen ) ? 1 : 0;
        my $web = ref $ret eq 'HASH' ? $ret->{web_pid} : 'noreturn';
        sprintf '%s/%d/%d/%d/%d/%d/%d/%s',
          $died ? 'die' : 'ok', $same,
          $alpha_claimed ? 1 : 0, $beta_stopped ? 1 : 0,
          $alpha_named ? 1 : 0, $live{618001} ? 1 : 0,
          $live{618002} ? 0 : 1,
          defined $web ? $web : 'undef' }
    elsif ( $cell =~ /\Arealgate(exact|recycled|notoken|otherscope|legacy)\z/ ) {
        # Ruth slice B: the real Windows ajax cash-out with
        # the gate whole - _record_proves_pid, _checked_proof,
        # _gated_signal and _send_signal are the product's
        # own, nothing stubbed between the record and the
        # fake taskkill's argv. Only the surroundings stand
        # staged: no procfs (as Windows), the record file and
        # its reader, and liveness read from the same state
        # file the fake CIM/taskkill writes, so TERM, the
        # grace, the recheck before KILL and the verdict all
        # judge one truth. A check-once-then-bare-kill fix
        # taskkills the stranger with /F and reds on argv.
        my $shape = $1;
        my $dir = $ENV{FAKE618_OUT}; $dir =~ s{[/\\][^/\\]+\z}{};
        my $record = "$dir/ajax618.json";
        open my $rf, '>', $record or die $!;
        print {$rf} '{"pid":618001}'; close $rf;
        *Developer::Dashboard::RuntimeManager::_proc_tree_rows =
          sub { undef };
        *Developer::Dashboard::RuntimeManager::_pid_is_running = sub {
            my $st = '';
            if ( open my $sf, '<', $ENV{FAKE618_STATE} ) {
                local $/; $st = <$sf> || ''; close $sf }
            $st eq 'dead' ? 0 : 1 };
        $rt->{paths} = bless {}, 'Fake618Store';
        my %rec = ( pid => 618001, file => $record, pgid => 618001,
                    stored_pairs => [] );
        @rec{qw(startticks starttime)} = ( '123456', '123456' )
          if $shape ne 'notoken';
        if ( $shape ne 'legacy' ) {
            $rec{kind}    = 'ajax';
            $rec{runtime} = $shape eq 'otherscope' ? '/other618' : '/root618';
            $rec{home}    = '/home618';
        }
        *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records =
          sub { ( {%rec} ) };
        my $v = $rt->_terminate_recorded_ajax_trees;
        sprintf '%s/%d', defined $v ? $v : 'undef', -f $record ? 1 : 0 }
    elsif ( $cell eq 'stampwin' || $cell eq 'stampps' ) {
        # Hostile read f0f12dea5: the descendant live-holder
        # gate re-reads identity at the send through
        # _live_start_stamp, today a bare unbounded system()
        # (PowerShell CIM, or ps where procfs is absent), so
        # a hung identity read defeats the shared ceiling
        # inside the very gate 479 requires. The real
        # _signal_proven and live-holder gate run whole; only
        # _signal_proof_holds stands stubbed by the common
        # staging (descent is 479's own pins, not this bound).
        # The resolver seam is stubbed to the fake in both
        # namespaces a fix could call it through, so routing
        # through _powershell_command reaches the same fake
        # the bare PATH name reaches today; the bound, not
        # the spelling, is judged.
        *Developer::Dashboard::CommandRunner::_powershell_command =
          sub { $fake };
        *Developer::Dashboard::ProcessSupervision::_powershell_command =
          sub { $fake };
        *Developer::Dashboard::CommandRunner::is_windows =
          sub { $cell eq 'stampwin' ? 1 : 0 };
        Developer::Dashboard::CommandRunner::_signal_proven(
            'TASKKILL', 618001,
            { kind => 'descendant',
              rows => [ { pid => 618001,
                          started => $cell eq 'stampwin' ? '123456' : '0' } ] } ) }
    elsif ( $cell eq 'stampresolver' ) {
        # Iris re-attack 956890f5e: stampwin judges the bound,
        # not the spelling - a bare _bounded_system('powershell')
        # fix greens it. Clean PATH like census: only resolver
        # can reach fake; empty over bare decoy, fallback reds.
        my $resolved = ( $ENV{FAKE618_RESOLVER} || '' ) eq 'empty'
          ? '' : $fake;
        *Developer::Dashboard::CommandRunner::_powershell_command =
          sub { $resolved };
        *Developer::Dashboard::ProcessSupervision::_powershell_command =
          sub { $resolved };
        *Developer::Dashboard::CommandRunner::_taskkill_command =
          sub { $fake };
        *Developer::Dashboard::CommandRunner::is_windows = sub { 1 };
        my $dir = $fake =~ s{/[^/]+\z}{}r;
        local $ENV{PATH} = $resolved eq '' ? $dir : '/nonexistent618';
        my $bare = -e "$ENV{PATH}/powershell" ? 1 : 0;
        my $v = Developer::Dashboard::CommandRunner::_signal_proven(
            'TASKKILL', 618001,
            { kind => 'descendant',
              rows => [ { pid => 618001, started => '123456' } ] } );
        sprintf '%d/%s', $bare, defined $v ? $v : 'undef' }
    elsif ( $cell eq 'reap618' ) {
        # The real bounded road whole. Windows uses the real
        # System32 taskkill tree ender against this driver's own
        # cmd and fake child; the waitpid seam reports the ended
        # root as unavailable after that native tree termination.
        # POSIX ends the process group itself. The grace and reap
        # loops judged are the product's own on both.
        if ( $^O eq 'MSWin32' ) {
            my $end_tree =
              \&Developer::Dashboard::ProcessSupervision::_windows_end_bounded_tree;
            *Developer::Dashboard::ProcessSupervision::_windows_end_bounded_tree =
              sub {
                my ($pid) = @_;
                $WAIT618{root_pid} = $pid;
                my $killer = $end_tree->($pid);
                $WAIT618{killer_pid} = $killer if defined $killer && $killer > 0;
                return $killer;
              };
        }
        my $status =
          Developer::Dashboard::ProcessSupervision::_bounded_system($fake);
        sprintf '%d/%d/%d/%d/%d', $status >> 8, $WAIT618{minus} || 0,
          scalar keys %{ $WAIT618{seen} || {} }, $WAIT618{tree_end} || 0,
          $WAIT618{fallback_ended} || 0 }
    elsif ( $cell eq 'reap618stall' ) {
        die 'stalled taskkill helper pin requires native Windows'
          if $^O ne 'MSWin32';
        # Return a real child that sleeps past the helper grace, so the
        # product must kill and reap it before native fallback for the root.
        *Developer::Dashboard::ProcessSupervision::_windows_end_bounded_tree =
          sub {
            my ($pid) = @_;
            $WAIT618{root_pid} = $pid;
            my $killer = $spawn618->('sleep');
            $WAIT618{killer_pid} = $killer;
            if ( open my $fh, '>>', $ENV{FAKE618_LOG} ) {
                print {$fh} "PID=$killer\n";
                close $fh;
            }
            return $killer;
          };
        my $status =
          Developer::Dashboard::ProcessSupervision::_bounded_system(
            $^X, $ENV{FAKE618_HELPER}, 'bounded-hang' );
        sprintf '%d/%d/%d/%d/%d/%d/%d/%d', $status >> 8,
          $WAIT618{minus} || 0,
          scalar keys %{ $WAIT618{seen} || {} },
          $WAIT618{tree_end} || 0,
          $WAIT618{fallback_ended} || 0,
          $WAIT618{helper_kill} || 0,
          $WAIT618{helper_wait_finished} || 0,
          $WAIT618{root_reaped_before_helper} || 0 }
    elsif ( $cell eq 'reap618stalledhelper' ) {
        die 'stalled taskkill helper fallback pin requires native Windows'
          if $^O ne 'MSWin32';
        # Keep waitpid on the taskkill helper unconfirmed even after
        # the helper is signalled, and require one native fallback
        # signal to the still-owned command root before the bound ends.
        *Developer::Dashboard::ProcessSupervision::_windows_end_bounded_tree =
          sub {
            my ($pid) = @_;
            $WAIT618{root_pid} = $pid;
            my $killer = $spawn618->('sleep');
            $WAIT618{killer_pid} = $killer;
            if ( open my $fh, '>>', $ENV{FAKE618_LOG} ) {
                print {$fh} "PID=$killer\n";
                close $fh;
            }
            return $killer;
          };
        my $status =
          Developer::Dashboard::ProcessSupervision::_bounded_system(
            $^X, $ENV{FAKE618_HELPER}, 'bounded-hang' );
        sprintf '%d/%d/%d/%d', $status >> 8,
          $WAIT618{helper_kill} || 0,
          $WAIT618{native_fallback} || 0,
          $WAIT618{helper_wait_stalled} || 0 }
    elsif ( $cell eq 'censusresolver' ) {
        # Hostile read, item 2: the census hands the bare
        # name 'powershell' to the bounded road, so a .bat
        # fake is invisible to CreateProcess and a host with
        # PowerShell off PATH reads undef although the
        # resolver knows the SystemRoot install. PATH here
        # names no powershell at all, so only the resolver
        # seam, stubbed in both namespaces a fix could call
        # it through, can reach the fake; empty is the
        # resolver knowing nobody, which must stay unknown.
        my $resolved = ( $ENV{FAKE618_RESOLVER} || '' ) eq 'empty'
          ? '' : $fake;
        *Developer::Dashboard::CommandRunner::_powershell_command =
          sub { $resolved };
        *Developer::Dashboard::ProcessSupervision::_powershell_command =
          sub { $resolved };
        *Developer::Dashboard::CommandRunner::is_windows = sub { 1 };
        # Empty resolution rides the opposite staging: a
        # bare powershell decoy standing on PATH, so a fix
        # falling back to the bare name runs it and reds,
        # where a cleaned PATH would hide that fallback.
        my $dir = $fake =~ s{/[^/]+\z}{}r;
        local $ENV{PATH} = $resolved eq '' ? $dir : '/nonexistent618';
        my $bare = -e "$ENV{PATH}/powershell" ? 1 : 0;
        my $rows =
          Developer::Dashboard::CommandRunner::_process_census_rows();
        !$rows ? "$bare/undef"
          : sprintf '%d/%d/%d/%d/%s', $bare, scalar @{$rows},
            $rows->[0]{pid}, $rows->[0]{ppid}, $rows->[0]{started} }
    elsif ( $cell eq 'netstatresolver' ) {
        # Jenkins 1343: the netstat spelling itself, as
        # censusresolver and stampresolver judge theirs.
        # Clean PATH names no netstat at all, so on POSIX
        # only the resolver seam can reach the fake; on a
        # real Windows leg the bare name still finds System32
        # through CreateProcess, and there the exact fake
        # pid and the fake's own invoked log are what tell
        # the resolved fake from the leg's real scan, never
        # a free port both would answer nobody for. Empty
        # rides the opposite staging, a bare netstat decoy
        # standing on PATH and the whole listener road, so
        # a fix falling back to the bare name runs the decoy
        # and reds, and one handing the empty string to the
        # bounded road refuses over a PowerShell fallback
        # that could have answered.
        my $empty = ( $ENV{FAKE618_RESOLVER} || '' ) eq 'empty';
        $stub_netstat618->('') if $empty;
        my $dir = $fake_netstat618 =~ s{[/\\][^/\\]+\z}{}r;
        local $ENV{PATH} = $empty ? $dir : '/nonexistent618';
        my $bare = ( -e "$ENV{PATH}/netstat"
              || -e "$ENV{PATH}/netstat.bat" ) ? 1 : 0;
        my @pids = $empty
          ? $rt->_listener_pids_for_port(61987)
          : $rt->_listener_pids_for_port_via_netstat(61987);
        sprintf '%d/%s', $bare, @pids ? join( ',', @pids ) : 'none' }
    else { die "unknown cell $cell" }
};
my $err = $@ || '';
if (@polls618) {
    my @pre = defined $deadline618
      ? grep { $_ < $deadline618 } @polls618 : @polls618;
    _mark618( sprintf 'polls618=%d/%.2f/%d', scalar @pre,
        @pre > 1 ? $pre[-1] - $pre[0] : 0, scalar @polls618 );
}
_mark618('after-cell');
_finish618( $t0, $result, $err, \@warnings );
PERL

# Stop an owned child driver and wait for its reap. The input
# is the PID returned by open3; the output reports whether this
# process sent the terminating signal.
sub _cleanup_owned_child {
    my ($pid) = @_;
    return 0 if !defined $pid || $pid !~ /\A\d+\z/ || $pid < 1;
    local $?;
    my $wait = waitpid( $pid, WNOHANG );
    return 0 if $wait != 0;
    my $sent = kill 9, $pid;
    waitpid( $pid, 0 );
    return $sent ? 1 : 0;
}

ok( __PACKAGE__->can('_cleanup_owned_child'),
    'outer test process has its own owned-child cleanup helper' );

my @drivers;
END {
    for my $pid ( grep { $_ } @drivers ) {
        _cleanup_owned_child($pid);
    }
}

sub _run {
    my ( $cell, %env ) = @_;
    unlink $log;
    my $out = File::Spec->catfile( $tmp, 'out.txt' );
    unlink $out;
    my $marks_file = File::Spec->catfile( $tmp, 'marks.txt' );
    unlink $marks_file;
    my $driver_log = File::Spec->catfile( $tmp, 'driver.log' );
    unlink $driver_log;
    local %ENV = %ENV;
    $ENV{FAKE618_LOG}   = $log;
    $ENV{FAKE618_OUT}   = $out;
    $ENV{FAKE618_MARK}  = $marks_file;
    $ENV{FAKE618_PROOF} = 1;
    $ENV{FAKE618_HELPER} = $helper;
    $ENV{PATH} = join( $win ? ';' : ':', $fakebin, $ENV{PATH} || '' );
    delete $ENV{FAKE618_DEADLINE};
    delete $ENV{FAKE618_DIES};
    $ENV{$_} = $env{$_} for keys %env;
    # Real file handles, dup form only (Jenkins 1287,
    # Windows, the root staging bug): this used to pass a
    # pre-opened devnull handle bare, open3(my $in, $ofh,
    # $ofh, ...), and IPC::Open3 honours a standing handle
    # only as the '>&fd' dup string (the t/1011 precedent);
    # a bare handle is reopened as a pipe nobody ever reads.
    # So the driver stood on pipes for all of its stdio, its
    # stdin a pipe that never reached EOF on MSWin32, and
    # under Capture::Tiny plus the asynchronous system 1
    # spawn of the cmd .bat fake it hung the full 40 seconds
    # with text=[] invoked=[] - a staging pipe, not the
    # product, whose 15 second bound would have answered.
    # Now stdin is devnull itself (EOF at once, every
    # platform) and stdout and stderr are one real log file,
    # the identical dup string twice so open3 makes stderr a
    # dup of stdout, never a second pipe; what the driver
    # printed or died saying stands in the evidence instead
    # of a devnull nobody can read back. The driver's @INC
    # is this process's own, absolutised, not a bare -Ilib
    # that left every other road to PERL5LIB and the working
    # directory standing where the parent happened to stand.
    open my $nullfh, '<', File::Spec->devnull or die $!;
    open my $logfh, '>', $driver_log or die $!;
    my @inc = map { '-I' . File::Spec->rel2abs($_) }
      grep { defined $_ && !ref $_ && length $_ } @INC;
    my $out_dup = '>&' . fileno($logfh);
    my $started = time();
    my $pid = open3( '<&' . fileno($nullfh), $out_dup, $out_dup,
        $^X, @inc, $driver, $cell, $fake );
    push @drivers, $pid;
    # open3 gives a dup stdin away entire and closes the
    # parent copy of its fd; drop the handle now, before any
    # later open can reuse that fd under it.
    close $nullfh;
    # 40 seconds, not 12 (Jenkins 1281, Windows): the first
    # control's driver wrote nothing inside 12, cold perl and
    # module startup on that leg eating the whole parent
    # bound before the cell even stood. Nothing judged is
    # weakened: the driver's inside timer starts after its
    # requires and common stubs, so every inside bound
    # (< 2 controls, < 4 bounded, < 11 group cells) judges
    # the cell plus its per-cell staging, never startup,
    # and a 20 second fake hang left unbounded answers
    # inside about 20, red on its inside bound and on the
    # success it wrongly reports, or is killed here with
    # finished 0 when hangs stack. The parent bound only
    # stops startup and a hang hanging the leg.
    my $finished = 0;
    while ( time() - $started < 40 ) {
        my $r = waitpid( $pid, WNOHANG );
        if ( $r == $pid || $r == -1 ) { $finished = 1; last }
        sleep 0.05;
    }
    my $elapsed = time() - $started;
    if ( !$finished ) { _cleanup_owned_child($pid) }
    @drivers = grep { $_ != $pid } @drivers;
    close $logfh;
    my $text = '';
    if ( open my $fh, '<', $out ) { local $/; $text = <$fh> || '' }
    my $invoked = '';
    if ( open my $fh, '<', $log ) { local $/; $invoked = <$fh> || '' }
    my $marks = '';
    if ( open my $fh, '<', $marks_file ) {
        $marks = join ',', map { s/\s+\z//r } grep { /\S/ } <$fh>;
    }
    my $stdio = '';
    if ( open my $fh, '<', $driver_log ) { local $/; $stdio = <$fh> || '' }
    $stdio = substr( $stdio, 0, 500 ) if length $stdio > 500;
    my ($result) = $text =~ /RESULT=(\S+)/;
    my ($inside) = $text =~ /ELAPSED=([0-9.]+)/;
    my ($err)    = $text =~ /ERR=(.*?) WARN=/s;
    return { finished => $finished, elapsed => $elapsed, result => $result,
             err => $err || '', text => $text, invoked => $invoked, inside => $inside,
             marks => $marks, stdio => $stdio };
}

sub _evidence {
    my ($r) = @_;
    sprintf 'finished=%s elapsed=%.2f inside=%s fake=%s marks=[%s] stdio=[%s] text=[%s] invoked=[%s]',
      $r->{finished}, $r->{elapsed},
      defined $r->{inside} ? $r->{inside} : 'undef',
      $fake, $r->{marks} || '', $r->{stdio} || '', $r->{text}, $r->{invoked};
}

# The bound is not widened for Jenkins 1291 (Windows, hung
# send inside 4.27): 2 deadline + 0.25 grace is the road's
# own stated shape, and 4.27 is that plus its whole 2 second
# reap wait, meaning the kill or the reap never landed - a
# product fault this cell exists to name, where < 5 would
# pass a child never reaped at all. < 4 still leaves 1.75
# seconds over the stated grace and discriminates the 20
# second hang by five times over.
# Spawn-inclusive fast controls only. Two clocks, never
# mixed: the 12 second Windows record (Jenkins 1281) was
# the DRIVER's cold perl and module startup, outside the
# inside timer, and it neither justifies nor condemns an
# inside bound. Inside, the fake is cmd plus a bare perl
# with no product modules, and the seam premise below has
# already spawned it once before any control rides it, so
# the binary is warm. 6 is that warm cmd-plus-perl spawn
# allowance over the POSIX 2, not a figure derived from
# the 12; it still reds a 20 second hang. It does not prove
# no shorter grace was slept on Windows - a grace under
# the allowance greens there, and the POSIX < 2 and the
# no-spawn < 2 bounds (boot, spent _prompt, websocket) are
# the legs that judge that. Named, not hidden.
my $spawn_fast = $win ? 6 : 2;

# Leak judgement, unskipped, on the hung run itself: every
# pid the fake logged must be dead after a short settle.
# The fake hangs 20 seconds, so an abandoned child is
# still live to be caught. On Windows the logged pid is
# the perl child behind cmd, so a road ending only the
# root it spawned leaks that child and reds here; named
# bounds, unchecked: the cmd root itself (batch has no
# own pid to log) and the killer road's own argv. Dead is
# not reaped and is never claimed as such: the driver has
# exited by the time this reads, so a killed but unreaped
# child would have been reparented and reaped elsewhere.
sub _no_logged_pid_live {
    my ( $r, $name ) = @_;
    my @pids = $r->{invoked} =~ /^PID=(\d+)/gm;
    my $until = time() + 2;
    sleep 0.05 while grep { kill 0, $_ } @pids and time() < $until;
    my @live = grep { kill 0, $_ } @pids;
    ok( @pids >= 1 && !@live,
        "$name: every logged pid dead after the bound, none leaked ("
          . scalar(@pids) . ' logged)' )
      or diag _evidence($r) . " live=[@live]";
    return;
}
sub _bounded {
    my ( $r, $name, $ceiling ) = @_;
    $ceiling = 4 if !defined $ceiling;
    ok( $r->{finished} && defined $r->{inside} && $r->{inside} < $ceiling,
        "$name: returns inside the shared deadline" )
      or diag _evidence($r);
}

# The fake seam itself, named on its own before any cell
# rides it: list-form spawn of the absolute fake path, the
# asynchronous system form the bounded road uses on Windows,
# so a .bat that road cannot run reds here by name and never
# stands disguised as a product or startup failure below.
{
    unlink $log;
    local %ENV = %ENV;
    $ENV{FAKE618_LOG}  = $log;
    $ENV{FAKE618_MODE} = 'ok';
    my $status;
    if ($win) {
        my $pid = system 1, $fake, '/PID', '618001', '/F';
        if ( defined $pid && $pid > 0 ) { waitpid( $pid, 0 ); $status = $? }
        else { $status = -1 }
    }
    else { $status = system $fake, '/PID', '618001', '/F' }
    my $invoked = '';
    if ( open my $fh, '<', $log ) { local $/; $invoked = <$fh> || '' }
    is( $status, 0, "fake seam premise: list-form spawn of $fake exits clean" )
      or diag "status=$status invoked=[$invoked]";
    like( $invoked, qr/618001/,
        'fake seam premise: the fake really ran and logged its argv' )
      or diag "status=$status invoked=[$invoked]";
    unlink $log;
}

# The driver road itself, before any control rides it
# (Jenkins 1287): boot618 loads no product at all, and
# capturefake adds only Capture::Tiny around the fake spawn
# the product road makes, asynchronous system 1 of the .bat
# on Windows. Either red names the staging on its own line,
# with the marks saying how far the driver truly got; both
# green and a control hung below is a product require or the
# cell, never the pipes again.
{
    my $b = _run( 'boot618', FAKE618_MODE => 'ok' );
    ok( $b->{finished} && defined $b->{inside} && $b->{inside} < 2,
        'boot618 premise: driver boots, answers and exits fast, no product loaded' )
      or diag _evidence($b);
    is( $b->{result}, 1, 'boot618 premise: result reported' )
      or diag _evidence($b);
    is( $b->{marks}, 'boot,compiled,before-cell,after-cell',
        'boot618 premise: the marks road itself stands, boot to after-cell' )
      or diag _evidence($b);
    my $c = _run( 'capturefake', FAKE618_MODE => 'ok' );
    ok( $c->{finished} && defined $c->{inside} && $c->{inside} < ( $win ? $spawn_fast : 4 ),
        'capturefake premise: Capture::Tiny around the fake spawn answers fast, no product loaded' )
      or diag _evidence($c);
    is( $c->{result}, 1, 'capturefake premise: the fake exited clean under capture' )
      or diag _evidence($c);
    like( $c->{invoked}, qr/618001/,
        'capturefake premise: the fake really ran under capture and logged its argv' )
      or diag _evidence($c);
}

# Controls first: a normal command still works and is fast, so
# refusing or abandoning everything cannot pass.
for my $cell (qw(send collector command)) {
    my $r = _run( $cell, FAKE618_MODE => 'ok' );
    ok( $r->{finished} && defined $r->{inside} && $r->{inside} < $spawn_fast, "$cell control: normal stop fast" )
      or diag _evidence($r);
    is( $r->{result}, 1, "$cell control: send reported" )
      or diag _evidence($r);
    like( $r->{invoked}, qr/618001/, "$cell control: taskkill really invoked" )
      or diag _evidence($r);
}
{
    my $r = _run( 'exact', FAKE618_MODE => 'ok' );
    is( $r->{result}, 8, 'exact control: eight pids ended' )
      or diag _evidence($r);
    is( scalar( () = $r->{invoked} =~ /PID=/g ), 8,
        'exact control premise: taskkill really invoked eight times, once per pid' )
      or diag _evidence($r);
    my $t = _run( 'tree', FAKE618_MODE => 'rows' );
    is( $t->{result}, 1, 'tree control: listing read' )
      or diag _evidence($t);
    like( $t->{invoked}, qr/PID=/,
        'tree control premise: the PowerShell listing really ran' )
      or diag _evidence($t);
    my $s = _run( 'send', FAKE618_MODE => 'slow', FAKE618_DEADLINE => 4 );
    is( $s->{result}, 1, 'boundary: a command finishing before the deadline succeeds' )
      or diag _evidence($s);
    like( $s->{invoked}, qr/PID=/, 'boundary premise: the slow command really ran' );
    ok( defined $s->{inside} && $s->{inside} >= 0.9,
        'boundary: the slow command was truly waited for, never answered before it finished' )
      or diag _evidence($s);
}

# Hung taskkill at every leaf.
for my $cell (qw(send collector command)) {
    my $r = _run( $cell, FAKE618_MODE => 'hang', FAKE618_DEADLINE => 4 );
    _bounded( $r, "$cell hung taskkill", 4 );
    is( $r->{result}, 0, "$cell hung taskkill: truthful failure, never success" );
    ok( $r->{finished} && $r->{err} eq '', "$cell hung taskkill: reported, not fatal" );
    like( $r->{invoked}, qr/618001/, "$cell hung taskkill: premise, it really ran" );
    _no_logged_pid_live( $r, "$cell hung taskkill" );
}
{
    my $r = _run( 'exact', FAKE618_MODE => 'hang', FAKE618_DEADLINE => 4 );
    _bounded( $r, 'exact hung taskkill, eight pids', 4 );
    is( $r->{result}, 0,
        'exact: one shared deadline, a hang per pid never multiplies' );
    like( $r->{invoked}, qr/PID=/,
        'exact hung premise: taskkill really ran and hung' );
    is( $r->{err}, '', 'exact hung taskkill: reported, not fatal' );
    _no_logged_pid_live( $r, 'exact hung taskkill, eight pids' );
}

# Scans charged to the same deadline.
for my $cell (qw(tree ps)) {
    my $r = _run( $cell, FAKE618_MODE => 'hang', FAKE618_DEADLINE => 4 );
    _bounded( $r, "$cell hung table read", 4 );
    # err '' beside undef: a die also encodes RESULT=undef,
    # so undef alone greened any death at all.
    ok( $r->{finished}
          && ( _named_die($r)
            || ( $r->{err} eq ''
              && ( $r->{result} eq 'undef' || $r->{result} eq '0' ) ) ),
        "$cell hung table read: named refusal or unknown by return, never any die, no invented rows" )
      or diag _evidence($r);
    like( $r->{invoked}, qr/PID=/,
        "$cell hung premise: the table command really ran" );
    _no_logged_pid_live( $r, "$cell hung table read" );
}
{
    my $r = _run( 'send', FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1 );
    is( $r->{invoked}, '',
        'charged: with the shared deadline already spent, no new command starts' );
    is( $r->{result}, 0, 'charged: spent deadline is a truthful failure' );
    my $e = _run( 'exact', FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1 );
    is( $e->{invoked}, '', 'charged: exact-pid road starts nothing past the deadline' );
}

# Failed KILL: reported with the survivor named, never fatal.
{
    my $r = _run( 'send', FAKE618_MODE => 'fail', FAKE618_DEADLINE => 4 );
    is( $r->{err}, '', 'failed KILL does not die' );
    is( $r->{result}, 0, 'failed KILL returns truthful failure' );
    like( $r->{text}, qr/618001/, 'failed KILL names the survivor' );
}

# Safety inside an availability ticket: time pressure never
# skips the identity gate.
for my $cell (qw(collector command)) {
    my $r = _run( $cell, FAKE618_MODE => 'ok', FAKE618_PROOF => 0,
        FAKE618_DEADLINE => 2 );
    is( $r->{invoked}, '', "$cell unproven: taskkill never invoked, deadline or not" );
    is( $r->{result}, 0, "$cell unproven: nobody signalled" );
}

{
    my $r = _run( 'default', FAKE618_MODE => 'ok' );
    ok( defined $r->{result} && $r->{result} =~ /\A\d+(?:\.\d+)?\z/
          && $r->{result} > 0 && $r->{result} <= 15,
        'production per-command bound stands and is at most 15 seconds' )
      or diag "default=$r->{result}";
}


# Iris attack: the 180 second shared ceiling itself.
{
    my $r = _run( 'constant', FAKE618_MODE => 'ok' );
    is( $r->{result}, 180, 'ceiling: RuntimeManager constant is 180 seconds' );
    my $c = _run( 'ceiling', FAKE618_MODE => 'ok' );
    like( $c->{result} || '', qr/\A(?:179|180)\/1\z/,
        'ceiling: stop_all sets one 180s deadline both phases inherit exact' )
      or diag "ceiling=$c->{result} $c->{text}";
    my $a = _run( 'ajax', FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1 );
    is( $a->{invoked}, '', 'nested: ajax burst never resets a spent shared deadline' );
    is( $a->{result}, 0, 'nested: spent deadline verdict truthful' );
}

# Census roads beyond the first five, hung at capture level.
for my $cell (qw(netstat lsof cmdcensus colcensus posixps title)) {
    SKIP: {
    skip 'POSIX process-table cells use the native Unix leg; Windows CIM cells are tested below', 4
      if $win && $cell =~ /\A(?:colcensus|posixps|title)\z/;
    my $r = _run( $cell, FAKE618_MODE => 'hang', FAKE618_DEADLINE => 4 );
    _bounded( $r, "$cell hung external command", 4 );
    like( $r->{invoked}, qr/PID=/, "$cell premise: fake really ran" );
    # err '' beside undef: a die also encodes RESULT=undef,
    # so only the named refusal may die here.
    ok( $r->{finished}
          && ( _named_die($r)
            || ( $r->{err} eq '' && ( $r->{result} || '' ) eq 'undef' ) ),
        "$cell hung verdict: named refusal or unknown undef by return, never any die, empty-clean or invented rows" )
      or diag _evidence($r);
    _no_logged_pid_live( $r, "$cell hung external command" );
    }
}

# Abandoned child and per-command behaviour with no deadline.
{
    my $r = _run( 'send', FAKE618_MODE => 'hang', FAKE618_PERCOMMAND => 2 );
    _bounded( $r, 'per-command bound used, no shared deadline standing' );
    is( $r->{result}, 0, 'per-command: truthful failure' );
    my ($fpid) = $r->{invoked} =~ /PID=(\d+)/;
    ok( $fpid && !kill( 0, $fpid ),
        'abandoned hung child dead, never leaked (reap itself unproven: driver exit reparents)' );
    # The pid was emitted by a completed child driver. Without a captured
    # start token, do not signal it from the parent process.
}

# Caller truth: a failed KILL leaves the stop verdict false
# and names the survivor, never claimed stopped.
{
    my $r = _run( 'ajax', FAKE618_MODE => 'fail', FAKE618_DEADLINE => 4 );
    is( $r->{result}, 0, 'caller: survivor keeps stop verdict false' );
    like( $r->{text}, qr/618001/, 'caller: survivor named in the verdict' );
}

# Iris re-attack: direct entries, not stop_all alone. The
# witnesses stand inside the real stop work (companion, late
# watch and ajax cash-out for web; targets and supervisor for
# collectors), so a deadline set beside the work, reset per
# phase, or cleared early reds. Empty stops are the control:
# clean undef / empty list beside the ceiling, so refusing
# everything cannot pass.
# Witness counts exact, measured on the real entries, not
# >= 2: web 3 (companion, late watch, ajax cash-out),
# collectors 2 (targets, then supervisor or target removal,
# never both), stop_all the 5 joined. A phase skipped or
# run twice reds by count.
for my $case ( [ directweb => 3 ], [ directcol => 2 ],
               [ directcolnames => 2 ], [ directall => 5 ] ) {
    my ( $cell, $witnesses ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'ok' );
    like( $r->{result} || '', qr/\A(?:179|180)\/1\/1\/1\/$witnesses\z/,
        "$cell: one 180s deadline through every phase, cleared after, clean return, $witnesses witnesses exact" )
      or diag "$cell=$r->{result} $r->{text}";
    is( $r->{err}, '', "$cell: direct stop not fatal" );
}
for my $case ( [ inheritweb => 3 ], [ inheritcol => 2 ] ) {
    my ( $cell, $witnesses ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'ok', FAKE618_DEADLINE => 37 );
    like( $r->{result} || '', qr/\A1\/1\/$witnesses\z/,
        "$cell: a standing deadline inherited exact and left standing, never reset or cleared, $witnesses witnesses exact" )
      or diag "$cell=$r->{result} $r->{text}";
}
for my $case ( [ diecol => 2 ], [ dieweb => 3 ], [ dieall => 5 ] ) {
    my ( $cell, $witnesses ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'ok' );
    like( $r->{result} || '', qr/\A(?:179|180)\/1\/1\/1\/$witnesses\z/,
        "$cell: own deadline cleared on a die too, no spent deadline leaked, $witnesses witnesses exact" )
      or diag "$cell=$r->{result} $r->{text}";
}

# Iris re-attack faults 2 and 3: _pkill_perl reset, and the
# census remainder. Control first: the burst really reaches
# taskkill for a proven pid, so the spent cell cannot pass on
# a burst that staged nobody.
{
    my $c = _run( 'pkill', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    like( $c->{invoked}, qr/618001/, 'pkill control: proven pid really signalled' );
    my $r = _run( 'pkill', FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1 );
    is( $r->{invoked}, '', 'nested: _pkill_perl never resets a spent shared deadline' );
    is( $r->{result}, 0, 'nested pkill: survivor verdict truthful' );
    _bounded( $r, 'pkill spent deadline' );
}
for my $cell (qw(ss pslistener foreignps identityps rtstate
                 colidentity coltitlewin colcreation coltitleposix colstate)) {
    SKIP: {
    skip 'POSIX process identity cells use the native Unix leg; Windows identity cells remain active', 4
      if $win && $cell =~ /\A(?:foreignps|identityps|rtstate|colcreation|coltitleposix|colstate)\z/;
    my $r = _run( $cell, FAKE618_MODE => 'hang', FAKE618_DEADLINE => 4 );
    _bounded( $r, "$cell hung external command", 4 );
    like( $r->{invoked}, qr/PID=/, "$cell premise: fake really ran" );
    # err '' beside undef: a die also encodes RESULT=undef,
    # so only the named refusal may die here.
    ok( $r->{finished}
          && ( _named_die($r)
            || ( $r->{err} eq '' && ( $r->{result} || '' ) eq 'undef' ) ),
        "$cell hung verdict: named refusal or unknown undef by return, never any die, empty-clean or invented rows" )
      or diag _evidence($r);
    _no_logged_pid_live( $r, "$cell hung external command" );
    }
}


# Hostile fault 1 (Ryan ruled: unknown refuses). A scan ended
# at its bound answers 124 with no rows, and empty was read as
# nobody: hung ss released the port, a spent deadline did the
# same, hung ps made _pkill_perl a clean success over whoever
# stood, and the PowerShell listener fallback answered ().
# Mechanism-free: a false verdict or a named die both refuse;
# success, released or clean never does. The per-command cells
# keep the shared deadline far away, so checking the clock
# after the scan cannot pass - the 124 itself must travel.
# Controls first, so refusing every scan cannot pass either.
sub _named_die {
    my ($r) = @_;
    # The product's refusal phrases only, never bare words
    # like process or port that any staging die carries:
    # the unknown-scan refusal whole, or a named collector
    # standing through its stop.
    return $r->{err} =~ /\Ad2 stop: .*refusing to report the stop clean|Collector '[^']+' (?:did not stop after TERM and KILL|workers did not stop|process group survivors withheld)/s;
}
sub _refuses {
    my ( $r, $name ) = @_;
    ok( $r->{finished}
          && ( ( defined $r->{result} && $r->{result} eq '0' ) || _named_die($r) ),
        "$name: false verdict or named die, never success" )
      or diag "finished=$r->{finished} text=$r->{text}";
}
sub _prompt {
    my ( $r, $name ) = @_;
    ok( $r->{finished} && defined $r->{inside} && $r->{inside} < 2,
        "$name: spent deadline returns promptly, no uncharged sleep" )
      or diag "finished=$r->{finished} elapsed=$r->{elapsed} text=$r->{text}";
}
{
    my $e = _run( 'portscan', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $e->{result}, 1, 'control: genuinely empty fast ss scan still released' );
    my $l = _run( 'portscan', FAKE618_MODE => 'listener', FAKE618_DEADLINE => 30 );
    is( $l->{result}, 0, 'control: live ss listener not released' );
    my $w = _run( 'portscanwin', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $w->{result}, 1, 'control: genuinely empty fast PowerShell fallback still released' );
    my $p = _run( 'listenerwin', FAKE618_MODE => 'pids', FAKE618_DEADLINE => 30 );
    is( $p->{result}, 1, 'control: PowerShell fallback still reads a live listener' );
    SKIP: {
    skip 'POSIX ps scan control; Windows CIM control is tested above', 1 if $win;
    my $k = _run( 'pkillscan', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $k->{result}, 1, 'control: genuinely empty fast ps scan is a clean burst' );
    }
}
for my $case (
    [ 'portscan',      'hung ss, per-command bound, deadline standing' ],
    [ 'portscanwin',   'hung PowerShell listener fallback' ],
    [ 'pkillscan',     'hung ps under _pkill_perl' ],
    [ 'pkillscanwin',  'hung PowerShell table under _pkill_perl' ],
  )
{
    SKIP: {
    skip 'POSIX ps scan; Windows PowerShell process-table cell remains active', 3
      if $win && $case->[0] eq 'pkillscan';
    my ( $cell, $name ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'hang',
        FAKE618_DEADLINE => 30, FAKE618_PERCOMMAND => 2 );
    _refuses( $r, "unknown refuses: $name" );
    like( $r->{invoked}, qr/PID=/, "unknown refuses: $name premise, the scan really ran" );
    _bounded( $r, "unknown refuses: $name" );
    }
}
{
    my $r = _run( 'portscan', FAKE618_MODE => 'hang', FAKE618_DEADLINE => 4 );
    _refuses( $r, 'unknown refuses: ss hung to the shared deadline itself' );
    my $a = _run( 'portscanwinall', FAKE618_MODE => 'hang',
        FAKE618_DEADLINE => 30, FAKE618_PERCOMMAND => 1 );
    _refuses( $a, 'unknown refuses: hung netstat never falls through to a free port' );
    like( $a->{invoked}, qr/PID=/, 'unknown refuses: netstat premise, it really ran' );
    _bounded( $a, 'unknown refuses: hung netstat, per-command bound' );
}
for my $case (
    [ 'portscan',    'ss port release' ],
    [ 'portscanwin', 'PowerShell port release' ],
    [ 'pkillscan',   '_pkill_perl ps scan' ],
  )
{
    SKIP: {
    skip 'POSIX _pkill_perl scan; Windows PowerShell process-table cell remains active', 3
      if $win && $case->[0] eq 'pkillscan';
    my ( $cell, $name ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1 );
    _refuses( $r, "unknown refuses: spent deadline before $name" );
    is( $r->{invoked}, '', "unknown refuses: spent $name starts no scan" );
    _prompt( $r, "unknown refuses: spent $name" );
    }
}

# Hostile fault 2: sleep waits uncharged. With the deadline
# already spent the teardown bound slept 10.12 seconds, and
# the same shape stands in the Windows shutdown loop, the
# late-generation watch, both port-release waits, the POSIX
# ajax window, its fresh grace and settle, the collector
# supervisor, the collector confirmation, the group window,
# the workers and stop_loop's grace. Each cell stages work
# still standing on every poll, so prompt alone is not enough:
# the verdict must stay unclean - false, the survivor named in
# the return, or a named die. Controls keep refusal honest.
{
    my $g = _run( 'teardowngone', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $g->{result}, 1, 'wait control: a gone web pid is clean at once' );
    my $c = _run( 'lateclear', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $c->{result}, 'clean', 'wait control: a clear late watch stays clean' );
    my $n = _run( 'ajaxnone', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $n->{result}, 1, 'wait control: no ajax records is clean' );
}
for my $cell (qw(teardownwait winshutdown portwait winprovenwait
                 ajaxposix ajaxgrace supervisorwait ensurecollector
                 collectorworkers collectorloop)) {
    SKIP: {
    skip 'POSIX Ajax process-group waits; native Windows shutdown waits remain active', 2
      if $win && $cell =~ /\Aajax(?:posix|grace)\z/;
    my $r = _run( $cell, FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1 );
    _prompt( $r, "$cell" );
    _refuses( $r, "$cell: work remains, verdict not clean" );
    }
}
for my $case ( [ 'latewatch', 'standing618001' ],
               [ 'collectorgroup', 'standing618002' ] )
{
    my ( $cell, $standing ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1 );
    _prompt( $r, "$cell" );
    ok( $r->{finished}
          && ( ( $r->{result} || '' ) eq $standing || _named_die($r) ),
        "$cell: survivor named in the return or a named die, never clean" )
      or diag "text=$r->{text}";
}

# Blast radius of fault 1 (audit: CollectorRunner
# _is_managed_loop's title scan, stop_loop's else road,
# _terminate_loop_workers' bystander gate, CommandRunner
# _session_pids). The table scans learned to refuse a 124;
# the per-pid identity scans did not, and their callers read
# no answer as a negative answer: a hung title scan made a
# live loop unrecognized, so stop_loop swept no workers,
# marked it stopped and destroyed its record over it; a
# hung worker identity scan made a live recorded worker a
# bystander, deleted from the active set under a clean
# verdict; a hung ps under _session_pids read as an empty
# session, clean. Mechanism-free throughout: a false
# verdict or a named die refuses, the record or the active
# set must stand either way, and no assertion names where
# the refusal is raised. The collector cells keep the
# shared deadline standing far away and let the per-command
# bound end the scan, so a clock check after it cannot pass.
# Fast proven controls first, on both scan roads, so
# refusing every identity scan cannot pass either.
sub _scan_refuses {
    my ( $r, $name, $kept ) = @_;
    ok( $r->{finished} && ( $r->{result} || '' ) =~ $kept
          && ( $r->{result} !~ /\Adie/
            || $r->{text} =~ /d2 stop: .*refusing to report the stop clean|Collector '[^']+' (?:did not stop|workers did not stop)/s ),
        "$name: false verdict or named die, record kept, never clean" )
      or diag "finished=$r->{finished} text=$r->{text}";
}
for my $case (
    [ 'loopscan',    'ps title' ],
    [ 'loopscanwin', 'CIM title' ],
  )
{
    SKIP: {
    skip 'POSIX loop ps title; Windows CIM title cell remains active', 6
      if $win && $case->[0] eq 'loopscan';
    my ( $cell, $road ) = @{$case};
    my $c = _run( $cell, FAKE618_MODE => 'emit', FAKE618_DEADLINE => 30,
        FAKE618_EMIT =>
          'collector-loop-foreground --name x618 --runtime key618' );
    is( $c->{result}, 'pid/0/1',
        "loop control, $road: a fast proven loop stops clean, record cleaned only then" )
      or diag "text=$c->{text}";
    ok( $c->{finished} && defined $c->{inside} && $c->{inside} < $spawn_fast,
        "loop control, $road: fast" );
    like( $c->{invoked}, qr/PID=/, "loop control, $road premise: the scan really ran" );
    my $r = _run( $cell, FAKE618_MODE => 'hang',
        FAKE618_DEADLINE => 30, FAKE618_PERCOMMAND => 2 );
    _scan_refuses( $r, "unknown refuses: hung $road over a live loop",
        qr/\A(?:die|0)\/1\/0\z/ );
    like( $r->{invoked}, qr/PID=/,
        "unknown refuses: hung $road premise, the scan really ran" );
    _bounded( $r, "unknown refuses: hung $road" );
    }
}
for my $case (
    [ 'workerscan',    'ps worker title',
      'd2 collector worker: x618 --runtime key618' ],
    [ 'workerscanwin', 'CIM worker identity',
      'collector-worker-foreground --name x618 --loop-pid 618000 --runtime key618' ],
  )
{
    SKIP: {
    skip 'POSIX worker ps title; Windows CIM identity cell remains active', 6
      if $win && $case->[0] eq 'workerscan';
    my ( $cell, $road, $emit ) = @{$case};
    my $c = _run( $cell, FAKE618_MODE => 'emit', FAKE618_DEADLINE => 30,
        FAKE618_EMIT => $emit );
    is( $c->{result}, '1/0',
        "worker control, $road: a fast proven worker stops clean and leaves the set" )
      or diag "text=$c->{text}";
    ok( $c->{finished} && defined $c->{inside} && $c->{inside} < $spawn_fast,
        "worker control, $road: fast" );
    like( $c->{invoked}, qr/PID=/, "worker control, $road premise: the scan really ran" );
    my $r = _run( $cell, FAKE618_MODE => 'hang',
        FAKE618_DEADLINE => 30, FAKE618_PERCOMMAND => 2 );
    _scan_refuses( $r, "unknown refuses: hung $road, worker unverified",
        qr/\A(?:die|0)\/1\z/ );
    like( $r->{invoked}, qr/PID=/,
        "unknown refuses: hung $road premise, the scan really ran" );
    _bounded( $r, "unknown refuses: hung $road" );
    }
}

# _session_pids answers a command teardown, not only a
# stop, so its refusal is unconditional: the no-deadline
# cell is the pin, the deadline cell beside it. The ps road
# stands only where procfs is absent - on Linux the census
# reads /proc and no external scan exists to time out - and
# sessions are POSIX, so the Mac leg decides these cells for
# real; a procfs or Windows host skips them by name, never
# passes them on a census the fake never fed.
SKIP: {
    skip 'session ps road: procfs stands or Windows, the Mac leg decides', 10
      if $win || -d '/proc';
    my $e = _run( 'session', FAKE618_MODE => 'ok' );
    is( $e->{result}, 1,
        'session control: a genuinely empty fast ps census is clean' )
      or diag "text=$e->{text}";
    ok( $e->{finished} && defined $e->{inside} && $e->{inside} < $spawn_fast,
        'session control: fast' );
    my $l = _run( 'sessionlive', FAKE618_MODE => 'emit' );
    is( $l->{result}, 0,
        'session control: a live member the census lists is not clean' )
      or diag "text=$l->{text}";
    like( $l->{invoked}, qr/PID=/, 'session control premise: ps really ran' );
    for my $case (
        [ 'no stop deadline standing', {} ],
        [ 'deadline standing far away', { FAKE618_DEADLINE => 30 } ],
      )
    {
        my ( $name, $env ) = @{$case};
        my $r = _run( 'session', FAKE618_MODE => 'hang',
            FAKE618_PERCOMMAND => 2, %{$env} );
        _refuses( $r, "unknown refuses: hung session ps, $name" );
        like( $r->{invoked}, qr/PID=/,
            "unknown refuses: hung session ps, $name premise, ps really ran" );
        _bounded( $r, "unknown refuses: hung session ps, $name" );
    }
}

# Blast fault: a scan killed by a signal. _bounded_system
# answered the raw wait status, and every scan road reads
# its exit code as $? >> 8 - 0 for a signal death, however
# little output stood before it. So ss cut off mid-listing
# released the port and ps cut off mid-table made a clean
# burst, inside a stop, over whoever stood: the 124 refusal
# never saw a 124. The fake prints a partial, listenerless
# line and kills itself with TERM (default disposition, as
# the bounded spawn resets it), so only the death itself
# can refuse - no listener row does the work, and the
# shared deadline stands far away, so no clock check does
# either. Mechanism-free: a false verdict or a named die,
# and the direct cell asks only that a signal death's exit
# code, as callers read it, is nonzero (128 plus the signal
# is the usual shape; any nonzero is truthful). Fast empty
# controls beside them, so refusing every scan cannot pass.
# Signals are POSIX: a .bat fake cannot die by one, so the
# POSIX legs decide these cells and Windows skips by name.
SKIP: {
    skip 'signal death: POSIX only, a batch fake cannot die by a signal', 11
      if $win;
    my $e = _run( 'portscan', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $e->{result}, 1, 'signal control: fast empty ss scan still released' );
    my $k = _run( 'pkillscan', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $k->{result}, 1, 'signal control: fast empty ps scan is a clean burst' );
    my $o = _run( 'bounded', FAKE618_MODE => 'ok' );
    is( $o->{result}, 0, 'signal control: a command exiting 0 still answers 0' );
    my $d = _run( 'bounded', FAKE618_MODE => 'sigdie' );
    ok( $d->{finished} && defined $d->{result}
          && $d->{result} =~ /\A\d+\z/ && $d->{result} != 0,
        'signal death: _bounded_system exit code nonzero, never success' )
      or diag "text=$d->{text}";
    like( $d->{invoked}, qr/PID=/, 'signal death premise: the command really ran' );
    for my $case (
        [ 'portscan',  'ss killed mid-listing, port release' ],
        [ 'pkillscan', 'ps killed mid-table under _pkill_perl' ],
      )
    {
        my ( $cell, $name ) = @{$case};
        my $r = _run( $cell, FAKE618_MODE => 'sigdie', FAKE618_DEADLINE => 30 );
        _refuses( $r, "unknown refuses: $name" );
        like( $r->{invoked}, qr/PID=/,
            "unknown refuses: $name premise, the scan really ran" );
        _bounded( $r, "unknown refuses: $name" );
    }
}

# Blast fault: the collector tree eval swallow.
# _taskkill_verified_worker evals the Windows tree listing
# and rethrows nothing, so a listing ended at its bound -
# the named 124 refusal itself - read as no listing:
# descendants unknown, yet the root was taskkilled on its
# direct proof and the verdict came back clean, nobody
# refused, over a tree nobody listed. The fake tells its
# calls apart by argv: the unfiltered Win32_Process tree
# hangs, the filtered per-pid identity answers the proven
# worker fast, taskkill succeeds - so the real identity
# gate, token exact and all, is what lets the root through,
# and only the swallowed refusal can make it clean. The
# shared deadline stands far away and the per-command bound
# ends the tree, so a clock check cannot pass. Control
# first: the same worker with a listed proven descendant
# stops clean and both exact pids are taskkilled, so
# refusing every tree cannot pass. Mechanism-free: a named
# die, the root refused, or a refusal named in the verdict;
# clean never does. The road is Windows product logic run
# simulated: a .bat fake cannot discriminate a PowerShell
# script carrying pipes by argv, so Windows skips by name
# and the POSIX legs judge the eval, not Windows teardown.
SKIP: {
    skip 'collector tree argv fake: batch cannot discriminate the script', 6
      if $win;
    my $c = _run( 'coltree', FAKE618_MODE => 'treeok', FAKE618_DEADLINE => 30 );
    is( $c->{result}, '0/-/618002',
        'tree control: listed proven descendant sent, root clean' )
      or diag "text=$c->{text}";
    like( $c->{invoked}, qr{/PID 618002},
        'tree control premise: the descendant really taskkilled by exact pid' );
    ok( $c->{finished} && defined $c->{inside} && $c->{inside} < $spawn_fast,
        'tree control: fast' );
    my $r = _run( 'coltree', FAKE618_MODE => 'treehang',
        FAKE618_DEADLINE => 30, FAKE618_PERCOMMAND => 2 );
    ok( $r->{finished}
          && ( ( $r->{result} || '' ) =~ /\A(?:1\/|0\/[^-])/
            || ( ( $r->{result} || '' ) eq 'die'
              && $r->{text} =~ /d2 stop: .*refusing to report the stop clean/s ) ),
        'unknown refuses: hung collector tree, named die or unclean verdict, never clean over an unlisted tree' )
      or diag "finished=$r->{finished} text=$r->{text}";
    like( $r->{invoked}, qr/Win32_Process/,
        'unknown refuses: hung collector tree premise, the listing really ran' );
    _bounded( $r, 'unknown refuses: hung collector tree' );
}

# Ryan's ruling: a nonzero scan is unknown, refuse kill.
# Only the bound's own 124 (and a signal death's nonzero,
# once that lands) refused before; an ordinary failure -
# ss, ps or a PowerShell table exiting 1 with an access
# error, or empty - read as nobody: the port released, the
# burst clean, a live worker a bystander, the collector
# root taskkilled over a tree nobody listed. Mechanism-
# free: a false verdict or a named die refuses, clean
# never does, and the tree cell also asks that nobody was
# signalled on the unknown. Every cell stands inside a
# stop, deadline standing far away, so no clock check
# passes and no query outside a stop is judged here.
#
# The legitimate nobody, told apart where the tool tells
# it: ss, ps -eo and the CIM tables exit 0 on nobody, so
# any nonzero there is unknown, empty or not. lsof exits
# nonzero empty on no match, and netstat's no-match is
# taken the same way, so empty nonzero stays a clean
# control on those two roads and only the error shape -
# nonzero with stderr - refuses. Named bounds: an error
# that exits nonzero silent on lsof or netstat is byte-
# identical to no match and cannot be pinned apart; a
# per-pid ps -p nonzero empty is a gone pid's own shape,
# so only its stderr error is pinned, never the empty;
# the census roads already answer undef, unknown, on any
# nonzero and are not re-pinned; and the PowerShell
# listener script must make its legitimate nobody exit 0
# (Get-NetTCPConnection errors on no match under Stop) -
# the fake's empty exit 0 is that contract, the script's
# own shape is implementation's to true, judged on the
# Windows leg for real.
{
    my $e = _run( 'portscan', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $e->{result}, 1, 'nonzero control: fast empty ss, exit 0, still released' );
    SKIP: {
    skip 'POSIX ps control; Windows PowerShell process-table control remains active', 1 if $win;
    my $k = _run( 'pkillscan', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $k->{result}, 1, 'nonzero control: fast empty ps, exit 0, clean burst' );
    }
    my $w = _run( 'portscanwin', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $w->{result}, 1,
        'nonzero control: fast empty PowerShell listener, exit 0, still released' );
    my $n = _run( 'lsofscan', FAKE618_MODE => 'nomatch', FAKE618_DEADLINE => 30 );
    is( $n->{result}, 1,
        'nonzero control: lsof no match, empty nonzero, is legitimate nobody' )
      or diag "text=$n->{text}";
    like( $n->{invoked}, qr/lsof|-iTCP|PID=/,
        'nonzero control premise: lsof really ran' );
    my $l = _run( 'lsofcount', FAKE618_MODE => 'emit',
        FAKE618_DEADLINE => 30, FAKE618_EMIT => 'p618001' );
    is( $l->{result}, 1, 'nonzero control: lsof still reads a live listener' );
    my $m = _run( 'portscanwinall', FAKE618_MODE => 'netnomatch',
        FAKE618_DEADLINE => 30 );
    is( $m->{result}, 1,
        'nonzero control: netstat no match, empty nonzero, nobody, fallback empty' )
      or diag "text=$m->{text}";
    like( $m->{invoked}, qr/-ano/, 'nonzero control premise: netstat really ran' );
    my $t = _run( 'netcount', FAKE618_MODE => 'emit', FAKE618_DEADLINE => 30,
        FAKE618_EMIT => 'TCP 127.0.0.1:61987 0.0.0.0:0 LISTENING 618001' );
    is( $t->{result}, 1, 'nonzero control: netstat still reads a live listener' );
}
for my $case (
    [ 'portscan',       'fail',    'ss error, stderr, port release' ],
    [ 'portscan',       'nomatch', 'ss empty nonzero, no legitimate nobody shape' ],
    [ 'pkillscan',      'fail',    'ps error under _pkill_perl' ],
    [ 'pkillscan',      'nomatch', 'ps empty nonzero under _pkill_perl' ],
    [ 'pkillscanwin',   'fail',    'PowerShell process table error under _pkill_perl' ],
    [ 'portscanwin',    'fail',    'PowerShell listener error' ],
    [ 'portscanwin',    'nomatch', 'PowerShell listener empty nonzero' ],
    [ 'lsofscan',       'fail',    'lsof error, stderr, not its no match' ],
    [ 'portscanwinall', 'neterr',  'netstat error, stderr, not laundered by an empty fallback' ],
  )
{
    SKIP: {
    skip 'POSIX ps table failures; Windows process-table and listener cells remain active', 2
      if $win && $case->[0] eq 'pkillscan';
    my ( $cell, $mode, $name ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => $mode, FAKE618_DEADLINE => 30 );
    _refuses( $r, "unknown refuses: $name" );
    like( $r->{invoked}, qr/PID=/,
        "unknown refuses: $name premise, the scan really ran" );
    }
}
for my $case (
    [ 'loopscan',      'ps title error over a live loop', qr/\A(?:die|0)\/1\/0\z/ ],
    [ 'workerscan',    'ps worker title error',           qr/\A(?:die|0)\/1\z/ ],
    [ 'workerscanwin', 'CIM worker identity error',       qr/\A(?:die|0)\/1\z/ ],
  )
{
    SKIP: {
    skip 'POSIX ps title readers; Windows CIM title readers remain active', 2
      if $win && $case->[0] =~ /\A(?:loopscan|workerscan)\z/;
    my ( $cell, $name, $kept ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'fail', FAKE618_DEADLINE => 30 );
    _scan_refuses( $r, "unknown refuses: $name", $kept );
    like( $r->{invoked}, qr/PID=/,
        "unknown refuses: $name premise, the scan really ran" );
    }
}
SKIP: {
    skip 'collector tree argv fake: batch cannot discriminate the script', 3
      if $win;
    my $r = _run( 'coltree', FAKE618_MODE => 'treeerr', FAKE618_DEADLINE => 30 );
    ok( $r->{finished}
          && ( ( $r->{result} || '' ) =~ /\A(?:1\/|0\/[^-])/
            || ( ( $r->{result} || '' ) eq 'die'
              && $r->{text} =~ /d2 stop: .*refusing to report the stop clean/s ) ),
        'unknown refuses: CIM tree error, named die or unclean verdict, never clean' )
      or diag "finished=$r->{finished} text=$r->{text}";
    like( $r->{invoked}, qr/Win32_Process/,
        'unknown refuses: CIM tree error premise, the listing really ran' );
    unlike( $r->{invoked}, qr{/PID },
        'unknown refuses: nobody taskkilled on an unknown tree' );
}

# Ryan's ruling: ajax, same policy as serve - refuse,
# named. stop_web called the recorded-ajax cash-out and
# threw its verdict away on both branches, and the
# Windows cash-out itself answered clean over a live
# unproven record, so an unknown POSIX listing or an
# unproven Windows holder left the stop clean, the web
# record cleaned away over it. The real cash-out runs
# inside the real stop_web here: POSIX unknown is the
# listing that cannot be read, Windows unproven is a
# live record no token proves. Mechanism-free: 0, left
# standing, or a named die; the ajax record and the web
# record both stand either way, and ajax is named in the
# refusal, never a bare silent 0. Controls first: a
# record a listing proves gone and a proven live Windows
# worker the TERM fells both stop clean, records consumed
# only then, so refusing every ajax record cannot pass.
# Named bound: the escape cash-outs beside stop_web, whose
# deferred KILL is their ruled shape, are not judged here.
sub _ajax_refuses {
    my ( $r, $name ) = @_;
    ok( $r->{finished} && ( $r->{result} || '' ) =~ /\A(?:die|0)\/1\/0\z/,
        "$name: stop 0 or die, ajax record kept, web record not cleaned" )
      or diag "finished=$r->{finished} text=$r->{text}";
    ok( $r->{text} =~ /ajax/i
          && $r->{text} =~ /unknown|unproven|standing|not proven|refus|listing|left/i,
        "$name: the refusal names ajax and why" )
      or diag "text=$r->{text}";
}
{
    SKIP: {
    skip 'POSIX Ajax gone record control; Windows Ajax native record cells remain active', 2 if $win;
    my $g = _run( 'ajaxwebgone', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $g->{result}, 'undef/0/1',
        'ajax control, POSIX: a record proven gone stops clean, records consumed only then' )
      or diag "text=$g->{text}";
    ok( $g->{finished} && defined $g->{inside} && $g->{inside} < $spawn_fast,
        'ajax control, POSIX: fast' );
    }
    my $p = _run( 'ajaxwebproven', FAKE618_MODE => 'rows', FAKE618_DEADLINE => 30 );
    is( $p->{result}, 'undef/0/1',
        'ajax control, Windows: a proven live worker stopped clean, records consumed only then' )
      or diag "text=$p->{text}";
    ok( $p->{finished} && defined $p->{inside} && $p->{inside} < $spawn_fast,
        'ajax control, Windows: fast' );
    SKIP: {
    skip 'POSIX unreadable Ajax listing; Windows unproven-holder case remains active', 2 if $win;
    my $u = _run( 'ajaxwebunknown', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    _ajax_refuses( $u, 'ajax unknown, POSIX listing unreadable' );
    }
    my $n = _run( 'ajaxwebunproven', FAKE618_MODE => 'rows', FAKE618_DEADLINE => 30 );
    _ajax_refuses( $n, 'ajax unproven, Windows live record no token proves' );
}

# True blast faults beside the rulings above (hostile audit,
# faults 1, 2, 7, 8 and 10). Not pinned here, for Ryan's
# scope ruling: a failed KILL collector road that stays
# fatal, the watcher ceiling, and the wait-group road -
# none is cheap and clear at these seams, and a contrived
# pin would judge the staging, not the product.
#
# Fault 1: no procfs, dead ajax worker. The listing road
# answers undef for ever on such a host, so unknown-refuses
# made one stale record unclean for ever, though the pid it
# names is not running and the record carries no retained
# pairs. No census is prescribed: the real listing road
# runs with procfs absent, so a census that learns to
# answer there and a dead-pid check pass alike - only the
# verdict is judged, clean with the record consumed. The
# live unknown cell above is the control beside it: a
# holder still running under an unreadable listing refuses
# and keeps both records. Named bound: a dead worker whose
# record carries retained pairs is not judged clean here;
# those pairs name pids no listing has cleared.
{
    SKIP: {
    skip 'POSIX no-procfs Ajax dead-pid road; Windows CIM cases remain active', 2 if $win;
    my $d = _run( 'ajaxwebdead', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $d->{result}, 'undef/0/1',
        'ajax dead, no procfs: a pid not running, no retained pairs, stops clean and the record is consumed, never unclean for ever' )
      or diag "text=$d->{text}";
    ok( $d->{finished} && defined $d->{inside} && $d->{inside} < $spawn_fast,
        'ajax dead, no procfs: fast' );
    }
}

# Fault 2: Windows recycled ajax, the serve policy. A
# holder whose token is readable and different is proven
# gone - the worker the record names is not that process -
# yet unproven-or-recycled stood as one unclean verdict, so
# the record was unclean for ever and never unlinked. The
# real record proof runs: the CIM row is the only token
# evidence, exact beside it so refusing or consuming every
# record cannot pass, and a holder listed with no readable
# token still refuses, records kept, nobody signalled on
# either unknown or the stranger.
{
    my $x = _run( 'ajaxwebtokenexact', FAKE618_MODE => 'rows',
        FAKE618_DEADLINE => 30 );
    is( $x->{result}, 'undef/0/1/1',
        'ajax control, Windows token exact: the real proof lets the TERM through, clean, record consumed' )
      or diag "text=$x->{text}";
    like( $x->{invoked}, qr/Win32_Process/,
        'ajax control premise: the CIM token read really ran' );
    my $r = _run( 'ajaxwebrecycled', FAKE618_MODE => 'recycled',
        FAKE618_DEADLINE => 30 );
    is( $r->{result}, 'undef/0/1/0',
        'ajax recycled, Windows: readable different token is proven gone, clean, record unlinked, stranger never signalled' )
      or diag "text=$r->{text}";
    like( $r->{invoked}, qr/Win32_Process/,
        'ajax recycled premise: the CIM token read really ran' );
    my $n = _run( 'ajaxwebnotoken', FAKE618_MODE => 'notoken',
        FAKE618_DEADLINE => 30 );
    ok( $n->{finished} && ( $n->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/0\z/,
        'ajax unreadable, Windows: no readable token still refuses, records kept, nobody signalled' )
      or diag "text=$n->{text}";
    ok( $n->{text} =~ /ajax/i
          && $n->{text} =~ /unknown|unproven|standing|not proven|refus|listing|left|token/i,
        'ajax unreadable, Windows: the refusal names ajax and why' )
      or diag "text=$n->{text}";
}

# Fault 7: ss standing, netlink gone. Exit 255 with
# "Cannot open netlink socket: No such file or directory"
# was read as ss missing - 255 itself, and the words - so
# inside a stop the lsof and proc fallback giving nobody
# released the port over a scan that never answered. ss
# absent is the 127 Can't exec shape the bounded road
# itself writes, and that control still falls through
# clean, so refusing every fallback cannot pass. Fault 8:
# the same Can't exec shape from an absent lsof died as an
# unknown scan although the proc road beside it answers a
# holder; absent is not unknown where another road stands.
# Fault 10, pinned by shape: a fork or spawn failure in the
# bounded road answers 127 silent, and lsof and netstat
# read any silent nonzero as their no match - but no match
# is exit 1, never 127, and 127 silent is byte-identical
# to the spawn that never ran, so it refuses where the
# Can't exec absence falls through.
{
    my $g = _run( 'ssscan', FAKE618_MODE => 'ssgone', FAKE618_DEADLINE => 30 );
    is( $g->{result}, 1,
        'ss control: absent, 127 Cant exec, fallback nobody still released' )
      or diag "text=$g->{text}";
    my $r = _run( 'ssscan', FAKE618_MODE => 'netlink', FAKE618_DEADLINE => 30 );
    _refuses( $r, 'unknown refuses: ss 255 netlink, lsof and proc nobody never launder it clean' );
    like( $r->{invoked}, qr/-ltnp/,
        'unknown refuses: ss netlink premise, ss really ran' );
    my $c = _run( 'lsofproc', FAKE618_MODE => 'nomatch', FAKE618_DEADLINE => 30 );
    is( $c->{result}, 1,
        'lsof control: no match, the proc holder still read' )
      or diag "text=$c->{text}";
    my $a = _run( 'lsofproc', FAKE618_MODE => 'lsofgone', FAKE618_DEADLINE => 30 );
    is( $a->{result}, 1,
        'lsof absent: 127 Cant exec with the proc road answering does not die, the holder is read' )
      or diag "text=$a->{text}";
    is( $a->{err}, '', 'lsof absent: reported by the proc road, not fatal' );
    my $l = _run( 'lsofscan', FAKE618_MODE => 'lsof127', FAKE618_DEADLINE => 30 );
    _refuses( $l, 'unknown refuses: lsof 127 silent, a spawn that never ran, never its no match' );
    like( $l->{invoked}, qr/PID=/,
        'unknown refuses: lsof 127 premise, the road really ran' );
    my $n = _run( 'portscanwinall', FAKE618_MODE => 'net127',
        FAKE618_DEADLINE => 30 );
    _refuses( $n, 'unknown refuses: netstat 127 silent, never no match laundered by an empty fallback' );
    like( $n->{invoked}, qr/-ano/,
        'unknown refuses: netstat 127 premise, netstat really ran' );
}

# Hostile round on the ordinary-stops head (923cc466): the
# clean roads above each consume one shape nobody judged.
# Named unpinned here, for Ryan's scope ruling: (a) netstat
# absent on real Windows - the absence fallthrough is dead
# there, a spawn failure answering 127 silent and cmd exit 1
# with text, never the bounded road's 127 Cant exec, so a
# missing netstat refuses where PowerShell could answer, and
# only the real Windows leg can stage those shapes honestly;
# (b) the bounded road's waitpid < 0, answering exit 1
# silent, byte-identical to lsof and netstat no match;
# (c) the EPERM probe - kill 0 answering false for a live
# process of another user, so liveness reads dead; (d) the
# unchecked record unlink, a failed unlink still reported
# consumed clean. None is cheap and clear at these seams.

# Fault 1: no procfs, dead ajax leader, its group still
# standing. The dead-pid road (RuntimeManager, the no-listing
# cash-out) unlinked on the pid alone: a worker that exited
# leaving a live child in its group, no retained pairs, was
# consumed clean over that child, records and all - the
# ordinary macOS orphan shape. The group here is real (see
# the driver): leader dead and reaped, child live in its
# group, that premise asserted on its own. Mechanism-free: a
# group probe or a census, but the verdict refuses, both
# records stand, and the unproven child is left alive,
# never group-signalled on age or membership alone. Control
# beside it: the whole real group gone still stops clean,
# so refusing every no-procfs record cannot pass; the fake
# dead cell above stands too.
SKIP: {
    skip 'real process group: POSIX shape, no setsid on Windows', 5 if $win;
    my $g = _run( 'ajaxgroupgone', FAKE618_MODE => 'realps',
        FAKE618_DEADLINE => 30 );
    like( $g->{result} || '', qr/\Aundef\/0\/1\/0\/1\z/,
        'ajax control, no procfs: leader and whole group truly gone stops clean, record consumed, premise standing' )
      or diag "text=$g->{text}";
    my $r = _run( 'ajaxgroupstanding', FAKE618_MODE => 'realps',
        FAKE618_DEADLINE => 30 );
    like( $r->{result} || '', qr/\A(?:die|0|undef)\/\d\/\d\/1\/1\z/,
        'ajax group premise: leader dead, live child in its real group, child still alive after the stop' )
      or diag "text=$r->{text}";
    ok( $r->{finished}
          && ( $r->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/1\/1\z/,
        'ajax group standing, no procfs: refuses unclean, ajax record kept, web record not cleaned, never clean over the orphan' )
      or diag "finished=$r->{finished} text=$r->{text}";
    ok( $r->{text} =~ /ajax/i
          && $r->{text} =~ /unknown|unproven|standing|not proven|refus|listing|left|group/i,
        'ajax group standing: the refusal names ajax and why' )
      or diag "text=$r->{text}";
    ok( $r->{finished} && defined $r->{inside} && $r->{inside} < 11,
        'ajax group standing: answered inside the driver bound, never a hang' );
}

# Fault 2: the absence fallthrough where no road answered.
# ss absent and lsof absent (127 Cant exec) fell through to
# proc, and proc with no tables at all answered nobody, so
# a host with none of the three roads released every port.
# The tables stand only through their own seams here. A
# table standing empty is a road that answered and stays
# clean beside it, and a listening inode no fd attributes
# is a listener proven standing with its owner unknown,
# never nobody; that same inode attributed by a real fd
# symlink still reads its holder, so refusing every proc
# answer cannot pass.
{
    my $e = _run( 'portprocempty', FAKE618_MODE => 'lsofgone',
        FAKE618_DEADLINE => 30 );
    is( $e->{result}, 1,
        'no-road control: ss and lsof absent, proc table standing with nobody on the port, still released' )
      or diag "text=$e->{text}";
    my $r = _run( 'portnoroad', FAKE618_MODE => 'lsofgone',
        FAKE618_DEADLINE => 30 );
    _refuses( $r,
        'unknown refuses: ss absent, lsof 127 Cant exec, no proc tables, no road answered' );
    like( $r->{invoked}, qr/PID=/,
        'unknown refuses: no-road premise, the lsof road really ran' );
    my $i = _run( 'portinode', FAKE618_MODE => 'lsofgone',
        FAKE618_DEADLINE => 30 );
    _refuses( $i,
        'unknown refuses: proc listening inode no fd attributes, a listener standing, owner unknown' );
    like( $i->{invoked}, qr/PID=/,
        'unknown refuses: inode premise, the lsof road really ran' );
}
SKIP: {
    skip 'fd symlink staging: no socket symlink on Windows', 1 if $win;
    my $h = _run( 'portinodepid', FAKE618_MODE => 'lsofgone',
        FAKE618_DEADLINE => 30 );
    is( $h->{result}, 1,
        'inode control: the same listening inode attributed by its fd still reads the holder' )
      or diag "text=$h->{text}";
}

# Fault 3: lsof exit 1, stderr silent, a holder on stdout.
# No match was judged on the code and the silence alone, so
# the holder the scan itself printed was discarded and the
# port read nobody. Either honest road passes: the holder
# read, or the shape refused by name as unknown; nobody
# never does. Controls already standing above fence both
# sides: exit 1 silent and empty is the legitimate no
# match, exit 0 with the holder reads it.
{
    my $r = _run( 'lsofcount', FAKE618_MODE => 'lsofholder1',
        FAKE618_DEADLINE => 30 );
    ok( $r->{finished}
          && ( ( defined $r->{result} && $r->{result} eq '1' )
            || _named_die($r) ),
        'unknown refuses: lsof exit 1 silent with a holder on stdout, holder read or named die, never nobody clean' )
      or diag "finished=$r->{finished} text=$r->{text}";
    like( $r->{invoked}, qr/PID=/,
        'unknown refuses: lsof holder premise, the scan really ran' );
}

# Fault 4: Windows recycled ajax, the worker's child still
# naming it. A readable different token consumed the record
# on the one-pid CIM filter alone, but Windows never
# reparents: a child naming the recorded pid as parent,
# started after the worker and before the stranger, is the
# dead worker's own orphan standing, and consuming clean
# discarded the only record of it. The fake CIM tells the
# roads apart as the real one does - the one-pid filter
# names the stranger alone, an unfiltered or parent-filtered
# listing names the child - and that staging is asserted
# first, direct. Mechanism-free: refuse with the record
# kept and nobody signalled, or consume clean only with the
# child dealt with on a gated road and gone; the stranger
# is never signalled either way. Fence beside it: a child
# started after the stranger is the stranger's own, and
# that record still consumes clean untouched, as the
# childless recycled cell above does, so refusing every
# parent claimant cannot pass.
SKIP: {
    skip 'collector tree argv fake: batch cannot discriminate the script', 6
      if $win;
    my $cim = sub {
        my ($script) = @_;
        local %ENV = %ENV;
        $ENV{FAKE618_MODE} = 'recycledchild';
        $ENV{FAKE618_LOG}  = $log;
        open my $fh, '-|', $fake, '-Command', $script or die $!;
        local $/; my $out = <$fh> || ''; close $fh; $out;
    };
    is( $cim->("Get-CimInstance Win32_Process -Filter 'ProcessId = 618001'"),
        "618001\t1\t999999\n",
        'ajax child premise: the one-pid CIM filter names the stranger alone' );
    like( $cim->('Get-CimInstance Win32_Process'),
        qr/^618002\t618001\t200000$/m,
        'ajax child premise: the listing names the child, ppid the recorded pid, started before the stranger' );
    my $s = _run( 'ajaxwebrecycledstrangerchild',
        FAKE618_MODE => 'recycledstrangerchild', FAKE618_DEADLINE => 30 );
    is( $s->{result}, 'undef/0/1/0/0/1',
        'ajax control, Windows: a child started after the stranger is the strangers own, record still consumed clean, nobody signalled' )
      or diag "text=$s->{text}";
    my $r = _run( 'ajaxwebrecycledchild', FAKE618_MODE => 'recycledchild',
        FAKE618_DEADLINE => 30 );
    ok( $r->{finished}
          && ( ( $r->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/0\/0\/1\z/
            || ( $r->{result} || '' ) =~ /\Aundef\/0\/1\/0\/[1-9]\d*\/0\z/ ),
        'ajax recycled child, Windows: record kept unclean, or clean only with the orphan dealt with and gone, stranger never signalled' )
      or diag "finished=$r->{finished} text=$r->{text}";
    ok( ( $r->{result} || '' ) =~ /\Aundef\//
          || ( $r->{text} =~ /ajax/i
            && $r->{text} =~ /unknown|unproven|standing|not proven|refus|listing|left|child|tree/i ),
        'ajax recycled child: a refusal names ajax and why' )
      or diag "text=$r->{text}";
    like( $r->{invoked}, qr/Win32_Process/,
        'ajax recycled child premise: the CIM road really ran' );
}


# Blast round on the orphan head (604cd7e49). The recycled
# child judgement above stands only where a stranger holds
# the pid at the first pass; every other road to the same
# orphan was left unjudged.
#
# F1, first pass: a dead Windows ajax worker is skipped on
# liveness alone (RuntimeManager 4572, next if not running),
# so a live child still naming the recorded pid, started
# after the worker, is a clean stop and no listing is ever
# read. Windows never reparents: the child is the dead
# worker's own orphan, exactly as in the recycled cell.
# F1, grace: a proven worker ends on the TERM leaving that
# child standing, and the unlink at 4651 is unconditional
# once the pid is dead, so the only record of the orphan is
# destroyed over it, clean. F2: the grace recycled verdict
# is not latched - 4639 warns that the child stands and
# records nothing, so the stranger exiting just after that
# listing (the fake flips the shared state file gone as it
# answers it, and the liveness probe reads the same file)
# makes the unconditional unlink and the survivor grep both
# read nobody: clean over the child the stop itself named.
# F6: a holder whose token is older than the worker's. No
# child can start not before the worker and before that
# stranger, so the interval judgement is empty by
# construction and the record consumes clean over the
# orphan; tokens that cannot both be true of one pid are
# unknown, never proven gone. Mechanism-free throughout:
# refuse unclean with the record kept and the stranger or
# dead pid never signalled, or clean only with the orphan
# dealt with on a gated road and gone (the fake drops the
# child from its listing once a gated signal reaches it,
# so a re-listing fix is judged on a truthful table).
# Controls beside them: the same dead pid with no claimant
# in a listing that answered still stops clean, and the
# token-exact, recycled and stranger's-own-child cells
# above fence the grace and interval roads, so refusing
# every dead or recycled record cannot pass. Named bound:
# a child born after the last listing a stop reads is
# invisible to any of these cells; the races pinned are
# the ones the stop's own evidence already named.
SKIP: {
    skip 'collector tree argv fake: batch cannot discriminate the script', 12
      if $win;
    my $state = File::Spec->catfile( $tmp, 'state618' );
    my $win_run = sub {
        my ( $cell, $mode ) = @_;
        unlink $state, "$state.childgone";
        _run( $cell, FAKE618_MODE => $mode, FAKE618_DEADLINE => 30,
            FAKE618_STATE => $state );
    };
    my $cim = sub {
        my ( $mode, $script ) = @_;
        unlink $state, "$state.childgone";
        local %ENV = %ENV;
        $ENV{FAKE618_MODE}  = $mode;
        $ENV{FAKE618_LOG}   = $log;
        $ENV{FAKE618_STATE} = $state;
        open my $fh, '-|', $fake, '-Command', $script or die $!;
        local $/; my $out = <$fh> || ''; close $fh; $out;
    };
    is( $cim->( 'windeadchild',
            "Get-CimInstance Win32_Process -Filter 'ProcessId = 618001'" ),
        '',
        'ajax dead premise: the one-pid CIM filter names nobody, the worker is gone' );
    like( $cim->( 'windeadchild', 'Get-CimInstance Win32_Process' ),
        qr/^618002\t618001\t200000$/m,
        'ajax dead premise: the listing names the child, ppid the recorded pid, ticks after the workers 123456' );
    my $c = $win_run->( 'ajaxwebwindeadnochild', 'windeadnochild' );
    ok( $c->{finished}
          && ( $c->{result} || '' ) =~ /\Aundef\/[01]\/1\/0\/0\/0\z/,
        'ajax control, Windows: dead worker, listing answered with no claimant, still stops clean, nobody signalled' )
      or diag "finished=$c->{finished} text=$c->{text}";
    for my $case (
        [ 'ajaxwebwindeadchild', 'windeadchild', 0,
          'dead at the first pass, live child naming it' ],
        [ 'ajaxwebwingracechild', 'wingracechild', 1,
          'proven worker ends on the TERM, child standing in the grace' ],
        [ 'ajaxwebwingracerecycled', 'wingracerecycled', 1,
          'grace recycled, child named standing, stranger exits just after the listing' ],
        [ 'ajaxwebwinoldstranger', 'winoldstranger', 0,
          'holder token older than the worker, empty child interval' ],
      )
    {
        my ( $cell, $mode, $terms, $name ) = @{$case};
        my $r = $win_run->( $cell, $mode );
        ok( $r->{finished}
              && ( ( $r->{result} || '' )
                    =~ /\A(?:die|0)\/1\/0\/$terms\/0\/1\z/
                || ( $r->{result} || '' )
                    =~ /\Aundef\/0\/1\/$terms\/[1-9]\d*\/0\z/ ),
            "ajax orphan, Windows: $name - record kept unclean, or clean only with the orphan dealt with and gone, no stranger or dead pid signalled beyond the proven TERM" )
          or diag "finished=$r->{finished} text=$r->{text}";
        ok( ( $r->{result} || '' ) =~ /\Aundef\//
              || ( $r->{text} =~ /ajax/i
                && $r->{text} =~ /unknown|unproven|standing|not proven|refus|listing|left|child|tree|token|corrupt/i ),
            "ajax orphan: $name, a refusal names ajax and why" )
          or diag "text=$r->{text}";
    }
    my $g = $win_run->( 'ajaxwebwingracerecycled', 'wingracerecycled' );
    like( $g->{invoked}, qr/Win32_Process/,
        'ajax orphan premise: the CIM road really ran in the grace' );
}

# F4: the proc unattributed inode is never re-read. A
# listener that closes during the fd scan - the ordinary
# stop race, the serve ending under its own port judgement
# - leaves an inode no fd attributes, and the road dies
# unknown on a table that already names nobody, so an
# ordinary stop is unclean for a listener that is gone.
# The table here is rewritten by the fd seam itself, so the
# close stands inside the scan however the roads are
# ordered around it; any honest road passes, a re-read of
# the table, a retry of the judgement, or the wait asking
# again. The persistent inode cell above is the fence: an
# inode still standing unattributed still refuses, so
# waving every unattributed inode through cannot pass.
{
    my $r = _run( 'portinodeclosed', FAKE618_MODE => 'lsofgone',
        FAKE618_DEADLINE => 30 );
    is( $r->{result}, 1,
        'proc inode closed mid-scan: the table re-read names nobody, released clean, never a die over a listener already gone' )
      or diag "text=$r->{text}";
    like( $r->{invoked}, qr/PID=/,
        'proc inode closed premise: the lsof road really ran first' );
    ok( $r->{finished} && defined $r->{inside} && $r->{inside} < 11,
        'proc inode closed: answered inside the driver bound, never a hang' );
}

# Cheap blast: ss exit 0, a LISTEN row for the port and no
# pid= on it (another user's socket, ss without the rights
# to name its owner). The road reads pids alone
# (RuntimeManager 9276), so a listener the scan itself
# proved standing reads as nobody and the port is released
# clean over it. The fallback roads beside it give nobody,
# so merely falling through cannot pass either: a proven
# listener with its owner unknown refuses, as the proc
# inode does. Controls already standing above: empty ss
# released, a LISTEN row naming its pid not released.
{
    my $r = _run( 'ssscan', FAKE618_MODE => 'sspidless',
        FAKE618_DEADLINE => 30 );
    _refuses( $r,
        'unknown refuses: ss exit 0 LISTEN with no pid, a listener proven standing, owner unknown' );
    like( $r->{invoked}, qr/-ltnp/,
        'unknown refuses: ss pidless premise, ss really ran' );
}

# Cheap blast: a corrupt pgid of 1. The no-procfs group
# probe stands only for a pgid above 1, so a record naming
# init's group skips the probe whole and a dead leader is
# consumed clean over its real orphan group - the standing
# cell above with one field corrupt. Through the real
# record reader (see the driver), so normalising the
# corrupt field to the pid and refusing it outright are
# judged alike; the whole-group-gone control above fences
# refusing every no-procfs record.
SKIP: {
    skip 'real process group: POSIX shape, no setsid on Windows', 3 if $win;
    my $r = _run( 'ajaxgrouppgidone', FAKE618_MODE => 'realps',
        FAKE618_DEADLINE => 30 );
    like( $r->{result} || '', qr/\A(?:die|0|undef)\/\d\/\d\/1\/1\z/,
        'ajax pgid 1 premise: leader dead, live child in its real group, child still alive after the stop' )
      or diag "text=$r->{text}";
    ok( $r->{finished}
          && ( $r->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/1\/1\z/,
        'ajax pgid 1, no procfs: corrupt group field refuses unclean, record kept, web record not cleaned, never clean over the orphan' )
      or diag "finished=$r->{finished} text=$r->{text}";
    ok( $r->{text} =~ /ajax/i
          && $r->{text} =~ /unknown|unproven|standing|not proven|refus|listing|left|group|corrupt|pgid/i,
        'ajax pgid 1: the refusal names ajax and why' )
      or diag "text=$r->{text}";
}

# Blast round on the dead-orphan head (6d8319300). The
# judgements above each stand at one moment, and a process
# or a listener that moves between that moment and the
# verdict is read by neither.
#
# Named bounds, not pinned here, for Ryan's scope ruling:
# (a) a dead Windows record with no claimant is never
# consumed at the first pass - it stands clean for ever,
# the control above allowing either, and consuming it is a
# policy call, not a safety fault; (b) the unchecked
# record unlink, a failed unlink still reported consumed
# clean, standing from the earlier round; (c) the
# grandchild - the dead judgement reads direct claimants
# only, so a dead child leaving its own child naming it
# is invisible to a record that never named the child;
# (d) the proc roads uncharged - the fd and table scans
# carry no deadline check, so a vast or stalled procfs is
# bounded by nothing here; (e) the watcher ceiling and
# the wait-group road, standing unpinned from the earlier
# rounds, neither cheap nor clear at these seams.

# F1, the slow KILL. A proven worker standing through the
# grace takes the KILL, is still running at the dead gate
# (RuntimeManager 4722, so no child judgement runs), and
# dies before the survivor grep, which then reads nobody:
# clean over its standing child, the record the only name
# of that orphan left beside a clean verdict. The driver
# is stateful, not timed: the KILL arms one further
# running probe and the worker is dead from the next,
# however a fix orders its probes, and the shared state
# tells the fake CIM the same truth. F2, the unreadable
# listing. A full Win32_Process listing exiting 0 with no
# row at all - not even the reader - answers undef from
# the tree road, and _dead_ajax_child_standing (1648)
# reads no listing as no claimant, so the grace unlinks
# the record over the orphan the listing never judged;
# its own comment claims a failed listing dies in the
# scan, and exit 0 empty is the failure that does not.
# Controls beside them, green at this head: the same slow
# KILL with no claimant, and the same TERM death under a
# listing that answered with no claimant, both still stop
# clean, so refusing every slow or dead worker cannot
# pass; the proven and unproven cells above now stand
# under a listing that answered (rows, not an empty fake),
# so an unreadable-listing fix is not judged by staging
# that never meant to be unreadable. Mechanism-free: a
# final judgement, a wait after
# the KILL, or a named die all pass; clean only where the
# orphan was dealt with on a gated road and is gone.
SKIP: {
    skip 'collector tree argv fake: batch cannot discriminate the script', 10
      if $win;
    my $state = File::Spec->catfile( $tmp, 'state618' );
    my $win_run = sub {
        my ( $cell, $mode ) = @_;
        unlink $state, "$state.childgone";
        _run( $cell, FAKE618_MODE => $mode, FAKE618_DEADLINE => 30,
            FAKE618_STATE => $state );
    };
    my $cim = sub {
        my ( $mode, $st ) = @_;
        unlink $state, "$state.childgone";
        _write( $state, $st ) if defined $st;
        local %ENV = %ENV;
        $ENV{FAKE618_MODE}  = $mode;
        $ENV{FAKE618_LOG}   = $log;
        $ENV{FAKE618_STATE} = $state;
        open my $fh, '-|', $fake, '-Command',
          'Get-CimInstance Win32_Process' or die $!;
        local $/; my $out = <$fh> || ''; close $fh; $out;
    };
    is( $cim->( 'winemptycim', 'dead' ), '',
        'ajax empty CIM premise: the full listing exits 0 with no row at all' );
    like( $cim->( 'winslowkill', 'dead' ),
        qr/^618002\t618001\t200000$/m,
        'ajax slow KILL premise: once dead the listing names the child, ppid the recorded pid' );
    my $g = $win_run->( 'ajaxwebwingracenochild', 'wingracenochild' );
    is( $g->{result}, 'undef/0/1/1/0/0',
        'ajax control, Windows: TERM death, listing answered with no claimant, clean, record consumed' )
      or diag "text=$g->{text}";
    my $c = $win_run->( 'ajaxwebwinslowkillnochild', 'winslowkillnochild' );
    ok( $c->{finished}
          && ( $c->{result} || '' ) =~ /\Aundef\/[01]\/1\/[2-9]\d*\/0\/0\z/,
        'ajax control, Windows: the same slow KILL with no claimant still stops clean, TERM and KILL both sent' )
      or diag "finished=$c->{finished} text=$c->{text}";
    ok( $c->{finished} && defined $c->{inside} && $c->{inside} < 11,
        'ajax control, slow KILL: answered inside the driver bound' );
    my $r = $win_run->( 'ajaxwebwinslowkill', 'winslowkill' );
    ok( $r->{finished}
          && ( ( $r->{result} || '' )
                =~ /\A(?:die|0)\/1\/0\/[2-9]\d*\/0\/1\z/
            || ( $r->{result} || '' )
                =~ /\Aundef\/0\/1\/[2-9]\d*\/[1-9]\d*\/0\z/ ),
        'ajax slow KILL, Windows: running at the dead gate, dead before the survivor grep, child standing - record kept unclean, or clean only with the orphan dealt with and gone' )
      or diag "finished=$r->{finished} text=$r->{text}";
    ok( ( $r->{result} || '' ) =~ /\Aundef\//
          || ( $r->{text} =~ /ajax/i
            && $r->{text} =~ /unknown|unproven|standing|not proven|refus|listing|left|child|tree/i ),
        'ajax slow KILL: a refusal names ajax and why' )
      or diag "text=$r->{text}";
    like( $r->{invoked}, qr/Win32_Process/,
        'ajax slow KILL premise: the CIM road really ran' );
    my $e = $win_run->( 'ajaxwebwinemptycim', 'winemptycim' );
    ok( $e->{finished}
          && ( $e->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/1\/0\/1\z/,
        'ajax empty CIM, Windows: exit 0, no row at all, is unreadable - record kept unclean, web record not cleaned, never unlinked over the orphan' )
      or diag "finished=$e->{finished} text=$e->{text}";
    ok( $e->{text} =~ /ajax|listing|scan/i
          && $e->{text} =~ /unknown|unproven|standing|not proven|refus|listing|left|could not|unreadable|empty/i,
        'ajax empty CIM: the refusal names the listing and why' )
      or diag "text=$e->{text}";
}

# F3, the proc listener that moves between the scans
# (RuntimeManager 9812-9834). The unattributed inode is
# re-read, but only that inode is judged: a listener
# replaced during the fd scan - inode A closed, inode B
# standing unattributed on the same port in every later
# table - is not the inode that was refused, so the road
# hands B to the fd map alone, reads nobody and releases
# the port clean over a listener its own fresh table
# proved standing. Attribution lost between the scans is
# the same hole from the other side: the fd the first
# scan read is gone by the final map, the table's inode
# standing unchanged, and nobody is clean again. Any
# honest road passes - judging the fresh table whole, a
# retry, or the wait asking again until it refuses.
# Controls green at this head: the replacement attributed
# by its fd still reads its holder, and the persistent
# attributed inode still does, beside the closed-mid-scan
# and persistent-unattributed cells above, so refusing
# every moved listener cannot pass.
{
    my $r = _run( 'portinodereplaced', FAKE618_MODE => 'lsofgone',
        FAKE618_DEADLINE => 30 );
    _refuses( $r,
        'unknown refuses: proc inode replaced mid-scan, the fresh listener unattributed, never released over it' );
    like( $r->{invoked}, qr/PID=/,
        'unknown refuses: replaced inode premise, the lsof road really ran first' );
}
SKIP: {
    skip 'fd symlink staging: no socket symlink on Windows', 4 if $win;
    my $h = _run( 'portinodereplacedpid', FAKE618_MODE => 'lsofgone',
        FAKE618_DEADLINE => 30 );
    is( $h->{result}, 1,
        'inode control: the replacement listener attributed by its fd still reads the holder' )
      or diag "text=$h->{text}";
    my $p = _run( 'portinodepid', FAKE618_MODE => 'lsofgone',
        FAKE618_DEADLINE => 30 );
    is( $p->{result}, 1,
        'inode control: attribution standing through both scans still reads the holder' )
      or diag "text=$p->{text}";
    my $r = _run( 'portinodelost', FAKE618_MODE => 'lsofgone',
        FAKE618_DEADLINE => 30 );
    _refuses( $r,
        'unknown refuses: proc attribution lost between the scans, the listening inode still standing, never nobody clean' );
    like( $r->{invoked}, qr/PID=/,
        'unknown refuses: lost attribution premise, the lsof road really ran first' );
}

# F4: lsof answering nobody launders a proven proc inode.
# The proc road is required only where lsof never
# answered, so lsof no match (exit 1 silent - another
# user's socket is exactly that shape) beside a proc
# table proving a listening inode no fd attributes reads
# nobody clean: the scan that proved the listener is the
# one not judged. Controls green at this head fence the
# naive fix both ways: lsof nobody with the table empty
# stays released, lsof nobody with no table at all stays
# released (macOS, where lsof is the road), and the same
# inode attributed still reads its holder.
{
    my $e = _run( 'portprocempty', FAKE618_MODE => 'nomatch',
        FAKE618_DEADLINE => 30 );
    is( $e->{result}, 1,
        'lsof control: nobody answered, proc table empty, still released' )
      or diag "text=$e->{text}";
    my $n = _run( 'portnoroad', FAKE618_MODE => 'nomatch',
        FAKE618_DEADLINE => 30 );
    is( $n->{result}, 1,
        'lsof control: nobody answered, no proc table at all, still released, never a die where lsof is the road' )
      or diag "text=$n->{text}";
    my $r = _run( 'portinode', FAKE618_MODE => 'nomatch',
        FAKE618_DEADLINE => 30 );
    _refuses( $r,
        'unknown refuses: lsof nobody over a proc listening inode no fd attributes, a listener proven standing' );
    like( $r->{invoked}, qr/PID=/,
        'unknown refuses: lsof inode premise, lsof really ran' );
}
SKIP: {
    skip 'fd symlink staging: no socket symlink on Windows', 1 if $win;
    my $h = _run( 'portinodepid', FAKE618_MODE => 'nomatch',
        FAKE618_DEADLINE => 30 );
    is( $h->{result}, 1,
        'lsof control: nobody answered, the attributed inode still reads the holder' )
      or diag "text=$h->{text}";
}

# F5, the ss pidless closing race. A LISTEN row with no
# pid dies on the first read inside the wait, so a
# listener closing under its own port judgement - the
# ordinary stop race the proc re-read above was fixed
# for - makes an ordinary stop fatal for a listener
# already gone: pidless on the first call, empty on every
# call after, and the wait never asks again. Any honest
# road passes, a re-read in the scan or the wait polling
# past an unproven listener to its own bound. The
# persistent pidless cell above is the fence, re-run
# beside it: a pidless listener standing on every call
# still refuses, so waving the shape through cannot pass.
SKIP: {
    skip 'ss stateful fake: POSIX road, batch cannot stage the race', 4
      if $win;
    my $state = File::Spec->catfile( $tmp, 'state618' );
    unlink $state, "$state.childgone";
    my $r = _run( 'ssscan', FAKE618_MODE => 'sspidlessclosing',
        FAKE618_DEADLINE => 30, FAKE618_STATE => $state );
    is( $r->{result}, 1,
        'ss pidless closing: pidless first, empty after, released clean, never a die over a listener already gone' )
      or diag "text=$r->{text}";
    like( $r->{invoked}, qr/-ltnp/,
        'ss pidless closing premise: ss really ran' );
    ok( $r->{finished} && defined $r->{inside} && $r->{inside} < 11,
        'ss pidless closing: answered inside the driver bound, never a hang' );
    my $p = _run( 'ssscan', FAKE618_MODE => 'sspidless',
        FAKE618_DEADLINE => 30 );
    _refuses( $p,
        'unknown refuses: ss pidless standing on every call still refuses' );
}

# F6: a corrupt pgid naming a dead third group. The
# no-procfs probe normalises 0 or 1 to the pid and trusts
# every other number whole, so a record whose pgid names
# a group that is truly dead - a real setsid leader gone
# with nobody in it, asserted in the premise - probes
# that group, reads nobody, and consumes a dead leader
# clean over its real orphan group, the standing cell
# above with one field corrupt. Through the real record
# reader, so probing the pid's own group beside the
# field, normalising a field that is not the spawn's
# shape, and refusing it outright are judged alike; a
# corrupt field over a gone group is not judged clean
# here, refusing it being an honest road. Control green
# at this head: the whole real group gone, field true,
# still stops clean.
SKIP: {
    skip 'real process group: POSIX shape, no setsid on Windows', 4 if $win;
    my $g = _run( 'ajaxgroupgone', FAKE618_MODE => 'realps',
        FAKE618_DEADLINE => 30 );
    like( $g->{result} || '', qr/\Aundef\/0\/1\/0\/1\z/,
        'ajax control, no procfs: true field, leader and whole group gone, still clean' )
      or diag "text=$g->{text}";
    my $r = _run( 'ajaxgrouppgidthird', FAKE618_MODE => 'realps',
        FAKE618_DEADLINE => 30 );
    like( $r->{result} || '', qr/\A(?:die|0|undef)\/\d\/\d\/1\/1\z/,
        'ajax pgid third premise: leader dead, live child in its real group, the named third group truly dead, child still alive' )
      or diag "text=$r->{text}";
    ok( $r->{finished}
          && ( $r->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/1\/1\z/,
        'ajax pgid third, no procfs: corrupt group field refuses unclean, record kept, web record not cleaned, never clean over the orphan' )
      or diag "finished=$r->{finished} text=$r->{text}";
    ok( $r->{text} =~ /ajax/i
          && $r->{text} =~ /unknown|unproven|standing|not proven|refus|listing|left|group|corrupt|pgid/i,
        'ajax pgid third: the refusal names ajax and why' )
      or diag "text=$r->{text}";
}

# A collector standing through TERM and KILL is a verdict,
# not a fatality. stop_loop dies naming it, and the
# stop_collectors loop re-died inside its targets, so every
# collector after the survivor was never even attempted and
# no verdict of any kind came back - a fleet held hostage by
# its first stubborn member, on both the structured road the
# command layer reads and the plain road stop_all reads.
# Alpha stands through a real TERM and a real KILL, witnessed
# as they are sent, and stands still at the end, asserted in
# the result; beta second must be attempted and stopped, the
# call must not die, and alpha must be named unclean and
# never claimed stopped, by omission with a warning or by a
# status that is not stopped. The deadline stands far away,
# so no spent budget excuses skipping beta. Control first:
# both ending on their TERM stops both clean, so refusing or
# failing every collector cannot pass.
{
    my $c = _run( 'colkillclean', FAKE618_MODE => 'ok',
        FAKE618_DEADLINE => 30 );
    is( $c->{result}, 'ok/1/1/1/0/0/1',
        'collector control: both end on TERM, both stopped clean, neither standing' )
      or diag "text=$c->{text}";
    like( $c->{invoked}, qr/signal TERM 618001.*signal TERM 618002/s,
        'collector control premise: both really signalled, alpha first' );
}
for my $case ( [ 'colkill', 'structured' ], [ 'colkillplain', 'plain' ] ) {
    my ( $cell, $road ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    like( $r->{invoked}, qr/signal TERM 618001\nsignal KILL 618001/,
        "failed collector KILL, $road premise: alpha really took TERM then KILL" )
      or diag "invoked=$r->{invoked}";
    like( $r->{result} || '', qr/\A(?:ok|die)\/\d\/\d\/\d\/\d\/1\/\d\z/,
        "failed collector KILL, $road premise: alpha still standing at the end" )
      or diag "text=$r->{text}";
    is( $r->{result}, 'ok/1/0/1/1/1/1',
        "failed collector KILL, $road: not fatal, beta attempted and stopped, alpha named unclean and never claimed stopped" )
      or diag "finished=$r->{finished} text=$r->{text} invoked=$r->{invoked}";
    like( $r->{invoked}, qr/signal TERM 618002/,
        "failed collector KILL, $road: the remaining collector really attempted after the survivor" );
    ok( $r->{text} =~ /alpha618/
          && $r->{text} =~ /did not stop|standing|failed|not proven|left/i,
        "failed collector KILL, $road: the verdict names the survivor and why" )
      or diag "text=$r->{text}";
}

# The WebSocket stop is charged to the shared deadline like
# every other stop road. Serving teardown now belongs to the
# companion controller; the staged controller below answers
# cleanly in the control case and waits only to the shared
# deadline in the wedged case. The real WebSocket::stop and
# RuntimeManager::stop_web must return inside the scaled bound,
# retain the companion on failure and report an unclean stop.
# A spent deadline answers promptly too, so a fresh private
# timeout beside $STOP_DEADLINE cannot pass.
{
    my $c = _run( 'wswedgedclean', FAKE618_MODE => 'ok',
        FAKE618_DEADLINE => 30 );
    like( $c->{invoked}, qr/stop c618 deadline=1/,
        'websocket control premise: the companion stop sees the shared deadline' )
      or diag "invoked=$c->{invoked} text=$c->{text}";
    is( $c->{result}, 'undef/0/0',
        'websocket control: companion stops cleanly and stop_web releases it' )
      or diag "text=$c->{text}";
    ok( $c->{finished} && defined $c->{inside} && $c->{inside} < 2,
        'websocket control: normal companion fast' );
    my $r = _run( 'wswedged', FAKE618_MODE => 'ok',
        FAKE618_DEADLINE => 2 );
    like( $r->{invoked}, qr/stop c618 deadline=1/,
        'wedged websocket premise: the companion stop sees the shared deadline' )
      or diag "invoked=$r->{invoked}";
    _bounded( $r, 'wedged websocket companion stop' );
    is( $r->{result}, '0/1/1',
        'wedged websocket: stop_web is unclean and retains the companion' )
      or diag "finished=$r->{finished} text=$r->{text}";
    ok( $r->{text} =~ /websocket|companion/i
          && $r->{text} =~ /deadline|timed|timeout|ceiling|bound|did not|standing|wedged|still running|never/i,
        'wedged websocket: the verdict names the companion and the bound it met' )
      or diag "text=$r->{text}";
    my $s = _run( 'wswedged', FAKE618_MODE => 'ok',
        FAKE618_DEADLINE => -1 );
    _prompt( $s, 'wedged websocket companion, spent deadline' );
    is( $s->{result}, '0/1/1',
        'wedged websocket, spent deadline: unclean at once, no fresh private timeout, companion retained' )
      or diag "finished=$s->{finished} text=$s->{text}";
}

# Jenkins 1281, macOS: a dead recorded pid killed an
# ordinary stop. _process_creation_epoch_posix falls to
# ps -o lstart= -p <pid> where procfs is absent, and the
# refusal exempted exit 1 only when silent - but macOS ps
# writes stderr for a dead or out-of-range pid, so the
# saved pid 444444 died "who stands is unknown" and the
# fallback never terminated the listener (t/09, death after
# test 383; t/09 stays the whole-stop pin on the Mac leg).
# Gone is narrower than exit 1 with empty stdout: the
# stderr must name the pid itself gone or out of range
# (444444, no such process or pid too large, the two
# wordings pinned here, so a fix regexing one vendor
# sentence reds on the other). A failure naming no pid is
# not gone at all - the generic ps cells at the end of
# this file pin that refusal, red on purpose until ruled.
# What must also refuse is a ps that could not look: access
# denied, and its POSIX spelling operation not permitted,
# exit 1 empty too, and reading those as gone would clean
# a stop over a holder nobody was allowed to see. All three
# per-pid ps readers take the same shape - creation time
# and both titles share the refusal, and a dead pid meets
# whichever the stop asks first - inside a stop, deadline
# standing far away, so no clock check passes. Controls
# first: a ps that answers is still read, epoch and title,
# so answering undef to every per-pid ps cannot pass.
SKIP: {
skip 'POSIX ps identity readers use the native Unix leg; Windows identity readers are exercised separately', 14
  if $win;
for my $case (
    [ 'pspidcreation', 'collector creation time',
      'Sat Dec 19 03:00:00 2026', 'epoch' ],
    [ 'pspidcoltitle', 'collector title', 'title618', 'title618' ],
    [ 'pspidrttitle',  'runtime title',   'title618', 'title618' ],
  )
{
    my ( $cell, $name, $emit, $want ) = @{$case};
    my $c = _run( $cell, FAKE618_MODE => 'emit',
        FAKE618_DEADLINE => 30, FAKE618_EMIT => $emit );
    is( $c->{result}, $want,
        "per-pid ps control, $name: a ps that answers is still read" )
      or diag "text=$c->{text}";
    my $g = _run( $cell, FAKE618_MODE => 'psgone', FAKE618_DEADLINE => 30 );
    is( $g->{result}, 'undef',
        "dead pid, $name: ps exit 1, empty stdout, stderr is gone, never a refusal that kills the stop" )
      or diag "text=$g->{text}";
    like( $g->{invoked}, qr/-p 444444/,
        "dead pid, $name premise: the per-pid ps really ran on the saved pid" );
    my $a = _run( $cell, FAKE618_MODE => 'fail', FAKE618_DEADLINE => 30 );
    ok( $a->{finished} && ( $a->{result} || '' ) eq 'die'
          && $a->{text} =~ /unknown|refus|scan failed/i,
        "access denied, $name: a ps that could not look refuses by name, never gone" )
      or diag "finished=$a->{finished} text=$a->{text}";
}
{
    my $g = _run( 'pspidcreation', FAKE618_MODE => 'psgone2',
        FAKE618_DEADLINE => 30 );
    is( $g->{result}, 'undef',
        'dead pid, other wording: a pid-naming gone line, not one vendor sentence' )
      or diag "text=$g->{text}";
    my $e = _run( 'pspidcreation', FAKE618_MODE => 'pseperm',
        FAKE618_DEADLINE => 30 );
    ok( $e->{finished} && ( $e->{result} || '' ) eq 'die'
          && $e->{text} =~ /unknown|refus|scan failed/i,
        'operation not permitted: the POSIX spelling of access denied refuses too' )
      or diag "finished=$e->{finished} text=$e->{text}";
}
}
# Ruth attack, slice A: cumulative charging. The spent (-1)
# cells above cannot tell a charged wait from a fix that
# checks the clock once at entry and then sleeps its whole
# natural window, resets or extends the clock on successful
# work, or stacks a private grace per phase. This section
# starts every wait BEFORE a live deadline and lets it cross.
# All twelve sleep-wait roads the spent table names are rerun
# crossing, none omitted: teardownwait, winshutdown, portwait,
# winprovenwait, ajaxposix, ajaxgrace, supervisorwait,
# ensurecollector, collectorworkers, collectorloop, latewatch
# and collectorgroup. The thirteenth, the WebSocket waitgroup,
# already crosses a live deadline in wswedged above. These
# cells spawn nothing - the standing work is staged at the
# poll seams - so the inside timer is the wait itself: at
# least 1.15 seconds says the wait ran (an entry refusal or a
# vacuous staging answers at once), never that it polled -
# that premise is witnessed at the seam itself below - and
# under 2.7 for a 1.5
# second deadline reds every natural window here (measured natural
# windows 3.25 to 11.5 seconds, the shortest collectorgroup)
# while leaving 1.2 seconds of scheduling slack on a loaded
# leg. The verdict must stay unclean, survivor named where the
# road names one.
sub _crosses {
    my ( $r, $name, $deadline ) = @_;
    ok( $r->{finished} && defined $r->{inside}
          && $r->{inside} >= $deadline - 0.35,
        "$name crossing premise: the wait really ran up to the live deadline, no entry refusal" )
      or diag _evidence($r);
    ok( $r->{finished} && defined $r->{inside}
          && $r->{inside} < $deadline + 1.2,
        "$name crossing: cut at the shared deadline, never its whole natural window" )
      or diag _evidence($r);
}
# The poll premise, staged not claimed (Ruth re-check,
# item 1). Timing and verdict alone greened check once,
# sleep min(remaining, natural) whole, refuse: true bounds
# over a pid dead 0.2 seconds after its TERM, the full grace
# waited anyway. The driver now witnesses every look at the
# seam each loop judges - liveness, listeners, the ajax
# standing read, the real Windows shutdown check counted
# through a delegating wrapper, the waitgroup count - with
# its clock. Before the deadline, never total: a loop whose
# charged sleeps run out spins its remaining nominal polls
# at once past the deadline, and those looks prove nothing.
# At least 4 looks spanning at least 0.8 seconds inside a
# 1.5 second budget (measured 14 to 17 looks over about 1.4
# seconds, 0.1 second intervals) reds one look, a spin at
# entry, and a spin after the sleep, with scheduling slack
# many times over. ajaxgrace alone is exempt, by design:
# its fresh-TERM grace is a fixed sleep with no condition
# to poll, and the settle poll after it is ajaxposix's own
# loop, witnessed there.
sub _poll_witness {
    my ($r) = @_;
    return $r->{marks} =~ /polls618=(\d+)\/([0-9.]+)\/(\d+)/
      ? ( $1, $2, $3 ) : ( 0, 0, 0 );
}
sub _really_polled {
    my ( $r, $name ) = @_;
    my ( $pre, $span ) = _poll_witness($r);
    ok( $pre >= 4 && $span >= 0.8,
        "$name poll premise: really re-checked before the deadline ($pre looks over $span seconds), never check once and sleep whole" )
      or diag _evidence($r);
}
for my $cell (qw(teardownwait winshutdown portwait winprovenwait
                 ajaxposix ajaxgrace supervisorwait ensurecollector
                 collectorworkers collectorloop)) {
    SKIP: {
    my $skip_count = $cell eq 'ajaxgrace' ? 3 : 5;
    skip 'POSIX Ajax process-group waits; Windows shutdown waits are exercised natively', $skip_count
      if $win && $cell =~ /\Aajax(?:posix|grace)\z/;
    my $r = _run( $cell, FAKE618_MODE => 'ok', FAKE618_DEADLINE => 1.5 );
    _crosses( $r, $cell, 1.5 );
    _really_polled( $r, $cell ) if $cell ne 'ajaxgrace';
    _refuses( $r, "$cell crossing: work remains, verdict not clean" );
    like( $r->{marks}, qr/shutdown-sleep-calls=[1-9]\d*/,
        'winshutdown: shutdown polling uses the package-local sleep seam' )
      if $cell eq 'winshutdown';
    }
}
for my $case ( [ 'latewatch', 'standing618001' ],
               [ 'collectorgroup', 'standing618002' ] )
{
    my ( $cell, $standing ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'ok', FAKE618_DEADLINE => 1.5 );
    _crosses( $r, $cell, 1.5 );
    _really_polled( $r, $cell );
    ok( $r->{finished}
          && ( ( $r->{result} || '' ) eq $standing || _named_die($r) ),
        "$cell crossing: survivor named in the return or a named die, never clean" )
      or diag "text=$r->{text}";
}

# Dies mid-wait, the behaviour the counters witness: the
# standing work ends 0.35 seconds into a wait whose deadline
# stands 30 seconds away, so only re-checking can answer
# before the natural window (3 to 10 seconds here). Clean,
# at or after the death - a vacuous gone-at-entry staging
# answers at once and reds on the floor - and under 1.8,
# where check-once-sleep-whole refuses at its whole window
# over work long gone. Every loop shape that can be staged
# dying takes it, the WebSocket waitgroup included (its
# count falls at 0.8, stop_web's own road before the
# companion being the wider staging). Two named counter-only
# shapes: winshutdown waits on this driver itself by real
# kill 0, which cannot die mid-wait and still report, and
# ajaxgrace's fixed grace above. The late watch dies too,
# judged on its own terms below: its return names every
# generation it admitted, gone or not, so time decides -
# the death plus its 2 second quiet window, never the 10
# second watch whole.
for my $case (
    [ 'teardownwait',     1,          0.35 ],
    [ 'portwait',         1,          0.35 ],
    [ 'winprovenwait',    1,          0.35 ],
    [ 'ajaxposix',        1,          0.35 ],
    [ 'supervisorwait',   1,          0.35 ],
    [ 'ensurecollector',  1,          0.35 ],
    [ 'collectorworkers', 1,          0.35 ],
    [ 'collectorloop',    1,          0.35 ],
    [ 'collectorgroup',   'clean',    0.35 ],
    [ 'wswedged',         'undef/0/0', 0.8 ],
  )
{
    SKIP: {
    skip 'POSIX Ajax process-group wait; Windows paths are exercised by native cells', 2
      if $win && $case->[0] eq 'ajaxposix';
    my ( $cell, $want, $dies ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30,
        FAKE618_DIES => $dies );
    ok( $r->{finished} && defined $r->{result} && $r->{result} eq $want
          && defined $r->{inside}
          && $r->{inside} >= $dies - 0.05 && $r->{inside} < 1.8,
        "$cell dies mid-wait: clean just after the death at $dies seconds, never the full grace over work gone, never gone at entry" )
      or diag _evidence($r);
    my ($looks) = _poll_witness($r);
    ok( $looks >= 3,
        "$cell dies mid-wait premise: the seam was really looked at ($looks looks), the death was seen, not assumed" )
      or diag _evidence($r);
    }
}
{
    my $r = _run( 'latewatch', FAKE618_MODE => 'ok',
        FAKE618_DEADLINE => 30, FAKE618_DIES => 0.35 );
    ok( $r->{finished} && defined $r->{inside}
          && $r->{inside} >= 2 && $r->{inside} < 5,
        'latewatch dies mid-wait: death plus its quiet window answers, never the 10 second watch whole' )
      or diag _evidence($r);
    my ($looks) = _poll_witness($r);
    ok( $looks >= 10,
        "latewatch dies mid-wait premise: polled through the death and the quiet window ($looks looks)" )
      or diag _evidence($r);
}

# Q blocking at f4b58d00, verified true at eb7b8a5ccc8:
# the Windows proven-descendant wait in
# _terminate_loop_workers slept bare, 20 polls of 0.1 per
# worker, while both sibling waits in the same sub were
# charged - so the ceiling was exceeded by up to 2 seconds
# PER WORKER, not once. The POSIX collectorworkers cells
# could never judge it, tree_proven standing empty there.
# Same three shapes as every other sleep wait: spent,
# crossing a live deadline, and dies mid-wait, so a fix
# that drops the wait, checks the clock once at entry, or
# sleeps whole and refuses each reds somewhere. Two
# workers, each dead at its taskkill with its descendant
# standing alone (pid-aware seam, Ruth attack 67d9d210),
# make the bare shape about 4 seconds spent and crossing
# alike - 2 seconds a worker with no charged wait before
# it - many times the slack. Deleting the descendant wait
# refuses at entry in the dies cell, where the descendant
# still stands; the poll witness counts descendant looks
# only.
{
    my $r = _run( 'wintreewait', FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1 );
    _prompt( $r, 'wintreewait' );
    _refuses( $r, 'wintreewait: proven descendants remain, verdict not clean' );
    my $c = _run( 'wintreewait', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 1.5 );
    _crosses( $c, 'wintreewait', 1.5 );
    _really_polled( $c, 'wintreewait' );
    _refuses( $c, 'wintreewait crossing: proven descendants remain, verdict not clean' );
    my $d = _run( 'wintreewait', FAKE618_MODE => 'ok',
        FAKE618_DEADLINE => 30, FAKE618_DIES => 0.35 );
    ok( $d->{finished} && defined $d->{result} && $d->{result} eq '1'
          && defined $d->{inside}
          && $d->{inside} >= 0.30 && $d->{inside} < 1.8,
        'wintreewait dies mid-wait: clean just after the death, never the full descendant grace over work gone, never gone at entry' )
      or diag _evidence($d);
    my ($looks) = _poll_witness($d);
    ok( $looks >= 3,
        "wintreewait dies mid-wait premise: the descendant was really looked at ($looks descendant looks)" )
      or diag _evidence($d);
}

# One cumulative slow-success cell, the central acceptance:
# eight exact-pid taskkills, each a slow SUCCESS of about 1.5
# seconds, under one 6.5 second deadline with cleanup reserved. Success is the point -
# a hung command was already judged, and a fix that resets or
# extends the clock whenever work succeeds, or checks it only
# at each command's entry, greens every hung and spent cell
# above. Charged whole: about three commands start, the one
# standing at the cleanup-reserve boundary is cut, no more start, and the
# ended count is honestly short of eight. A reset-on-success
# fix runs all eight (invoked 8, ended 8, about 12 seconds);
# an entry-only fix lets the third success finish past the
# deadline (ended 3). Counts carry spawn slack, the ended
# ceiling does not: two 1.5 second successes fit before the
# 2.5 second cleanup reserve in a 6.5 second budget; a third
# is cut before that reserve. The count and timing together
# judge that later commands do not reset the deadline.
# Windows is judged on the bounds spawn cannot falsify
# (Ruth re-check, item 2), never skipped and never by
# widening POSIX: this is a spawn cell, the fake is cmd
# plus a perl, and the file's own record is 12 seconds of
# cold startup on that leg, so the floors above - two
# starts, a success ended, and time inside the full 6.5
# second budget - red an
# innocent product for its spawns alone. The ceilings no
# spawn can move: three 1.5 second sleeps never fit a 4
# second budget however fast the spawn, so ended at most 2
# stands exact, the tail never starts, and under 10 seconds
# still reds a reset-on-success fix whole (eight sleeps
# alone are 12, before any spawn) while leaving cleanup
# reserve and scheduling slack. What slow spawn
# costs there is named, not hidden: entry-only charging
# may end only two on that leg and pass, so POSIX, where
# spawn is hundredths, decides entry-only; Windows decides
# reset, tail and ended ceiling for real.
{
    my $r = _run( 'exact', FAKE618_MODE => 'slow15', FAKE618_DEADLINE => 6.5 );
    my $invoked = () = $r->{invoked} =~ /^PID=/mg;
    ok( $invoked >= ( $win ? 1 : 2 ) && $invoked <= 4,
        "cumulative slow success: only the commands the one budget holds ever start (invoked $invoked of 8)" )
      or diag _evidence($r);
    ok( defined $r->{result}
          && $r->{result} =~ ( $win ? qr/\A[012]\z/ : qr/\A[12]\z/ ),
        'cumulative slow success: ended count honest and short, no success past the deadline, clock never reset' )
      or diag _evidence($r);
    ok( $r->{finished} && defined $r->{inside}
          && ( $win || $r->{inside} >= 4 )
          && $r->{inside} < 6.5,
        'cumulative slow success: the whole sequence answers inside one deadline, with cleanup time reserved' )
      or diag _evidence($r);
    unlike( $r->{invoked}, qr/61800[678]/,
        'cumulative slow success: the tail of the list never starts' );
}

# Stop_all composition, and the plain survivor. Cross: the
# collector or web phase may be first, but the real teardown
# waits eat the shared 2.5 second budget; the later phase must
# still be attempted without adding another grace. Survivor:
# web instant, alpha
# standing through TERM and KILL on the plain road, where the
# collectors list names only who stopped - alpha omitted from
# it AND named standing in the warning, beta stopped, so an
# omitted survivor can never read as a clean fleet.
{
    my $r = _run( 'all618cross', FAKE618_MODE => 'ok',
        FAKE618_DEADLINE => 2.5 );
    like( $r->{invoked}, qr/(?=.*webwait)(?=.*signal TERM 618001)/s,
        'stop_all composition premise: web wait and collector stop were both really attempted' )
      or diag _evidence($r);
    _crosses( $r, 'stop_all composition', 2.5 );
    is( $r->{result}, 'ok/1/0/1/1/1/1/0',
        'stop_all composition: one deadline exact both phases, web_pid 0 over the standing teardown pid, second phase survivor named unclean, beta stopped, nobody claimed clean' )
      or diag _evidence($r);
    my $v = _run( 'all618survivor', FAKE618_MODE => 'ok',
        FAKE618_DEADLINE => 2 );
    like( $v->{invoked}, qr/signal TERM 618001\nsignal KILL 618001/,
        'stop_all survivor premise: alpha really took TERM then KILL' )
      or diag _evidence($v);
    _crosses( $v, 'stop_all plain survivor', 2 );
    is( $v->{result}, 'ok/1/0/1/1/1/1/undef',
        'stop_all plain survivor: web clean undef, alpha never in the stopped list, named standing, beta stopped - no clean fleet' )
      or diag _evidence($v);
    ok( $v->{text} =~ /alpha618/ && $v->{text} =~ /standing|did not stop/i,
        'stop_all plain survivor: the verdict names the survivor and why' )
      or diag "text=$v->{text}";
}

# Timing on the no-spawn normal roads. Result alone let an
# always-sleep-the-full-grace fix, or a fixed private sleep in
# a direct entry, green every control above. These roads spawn
# nothing, so under 1.5 seconds inside is scheduling slack
# many times over their real cost (hundredths) and still reds
# any grace slept whole; spawn controls keep no such bound,
# cold startup on the Windows leg being the file's own named
# 12 second lesson. The clear late watch is the one honest
# exception: its quiet window is about 2 seconds by design,
# so it is bounded by that window plus slack, never called
# instant.
for my $case (
    [ 'teardowngone', 1,             { FAKE618_DEADLINE => 30 } ],
    [ 'ajaxnone',     1,             { FAKE618_DEADLINE => 30 } ],
    [ 'colkillclean', 'ok/1/1/1/0/0/1', { FAKE618_DEADLINE => 30 } ],
    # 179 or 180, the direct entries' own judgement above,
    # word for word: an exact 180 here was a second, stricter
    # spelling of the same encoded span.
    [ 'directweb',    qr/\A(?:179|180)\/1\/1\/1\/3\z/, {} ],
    [ 'directcol',    qr/\A(?:179|180)\/1\/1\/1\/2\z/, {} ],
    [ 'directall',    qr/\A(?:179|180)\/1\/1\/1\/5\z/, {} ],
  )
{
    my ( $cell, $want, $env ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'ok', %{$env} );
    ok( defined $r->{result}
          && ( ref $want ? $r->{result} =~ $want : $r->{result} eq $want ),
        "$cell normal road: clean result stands" )
      or diag _evidence($r);
    ok( $r->{finished} && defined $r->{inside} && $r->{inside} < 1.5,
        "$cell normal road: fast, no grace or private sleep taken whole" )
      or diag _evidence($r);
}
{
    my $r = _run( 'lateclear', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 30 );
    is( $r->{result}, 'clean', 'lateclear normal road: clear watch stays clean' );
    # Native macOS CI measured 3.86 seconds for these 20 clear
    # polls; keep the same 2 second quiet window with measured
    # platform slack, and keep the tighter bound on other legs.
    my $lateclear_ceiling = $^O eq 'darwin' ? 4.5 : 3.5;
    ok( $r->{finished} && defined $r->{inside}
          && $r->{inside} < $lateclear_ceiling,
        'lateclear normal road: inside its own quiet window plus slack, no longer sleep' )
      or diag _evidence($r);
}

# =================================================================
# Ruth attack slice B (ba8226bbf faults 2, 3, 4 and the generic
# ps half of 7): the identity recheck unstubbed, exact taskkill
# argv, every hung pid dead, a generic ps failure, and one real
# Windows shape cell. The ajaxweb driver above replaces
# _gated_signal, _gated_kill and _send_signal with one counter,
# so a check-once-at-entry then bare-kill fix, a /T tree kill of
# unproven descendants, or flags real taskkill rejects all
# greened it. Here the gate is the product's own and the fake's
# logged argv is judged byte for byte per call: /PID <pid> /F
# and nothing else means no /T, no /IM, no extra pid can hide.
# Named distinction, not a ban: ProcessSupervision ending its
# OWN unreaped hung child legitimately uses taskkill /PID <pid>
# /T /F by absolute System32 path (the child cannot have been
# recycled; POSIX ends its group the same way) - that road
# never rides the fake seam and nothing here forbids it. The
# gated roads, judging a recorded pid from a file, may never
# carry /T.
SKIP: {
    skip 'Ruth B argv and real-gate fake: batch cannot discriminate the script', 32
      if $win;
    # Every logged line judged, never only the canonical
    # shape (Ruth re-check, item 5): the old extractor kept
    # /PID first lines alone, so /F /PID <stranger>,
    # /IM perl.exe /F or a kill hidden in a PowerShell
    # script greened as nobody signalled. A line leaves
    # the judged list only as a pure CIM read - the
    # product's -NoLogo -NoProfile -Command shape reading
    # Win32_Process or a listener table, with no signal,
    # spawn or removal verb anywhere in its script. Every
    # other line, impure scripts and unparseable lines
    # included, stands in the list by its whole argv, so
    # an exact comparison reds on it whatever its spelling.
    my $nonread_argv = sub {
        my ($r) = @_;
        my @judged;
        for my $line ( split /\n/, $r->{invoked} ) {
            next if $line !~ /\S/;
            my ($argv) = $line =~ /\APID=\d+ (.*?)\s*\z/;
            if ( !defined $argv ) { push @judged, $line; next }
            next
              if $argv
              =~ /\A-NoLogo -NoProfile -Command .*\b(?:Get-CimInstance Win32_Process|Get-NetTCPConnection)\b/
              && $argv !~
              /Stop-Process|Start-Process|taskkill|Terminate|Remove-|Invoke-Expression|\.Kill\s*\(|\/IM\b|\/PID\b|\b(?:kill|iex|spps|wmic|pskill)\b|&/i;
            push @judged, $argv;
        }
        \@judged };
    my $state = File::Spec->catfile( $tmp, 'state618' );
    my $gate_run = sub {
        my ( $shape, $mode ) = @_;
        unlink $state, "$state.childgone";
        _run( "realgate$shape", FAKE618_MODE => $mode,
            FAKE618_DEADLINE => 30, FAKE618_STATE => $state ) };

    # Exact argv at the plain leaves first.
    my $s = _run( 'send', FAKE618_MODE => 'ok' );
    is_deeply( $nonread_argv->($s), ['/PID 618001 /F'],
        'exact argv, send KILL: /PID 618001 /F alone, no /T, no /IM, no extra pid' )
      or diag _evidence($s);
    my $e = _run( 'exact', FAKE618_MODE => 'ok' );
    is_deeply( $nonread_argv->($e),
        [ map { "/PID $_ /F" } 618001 .. 618008 ],
        'exact argv, exact road: one /PID <pid> /F call per pid, eight calls, nothing wider' )
      or diag _evidence($e);

    # The CommandRunner TASKKILL leaf itself (Ruth item 5):
    # its bare taskkill resolves to the fake first on the
    # driver's PATH, as its hung and control cells above
    # already prove, so its argv is stageable and judged
    # here, never named away. The proof gate stands stubbed
    # in this driver, as at the plain leaves above; what is
    # judged is the leaf's own spelling, one exact pid
    # forced and nothing wider, in any argument order.
    my $k = _run( 'command', FAKE618_MODE => 'ok' );
    is( $k->{result}, 1,
        'exact argv, CommandRunner leaf premise: the send reported' )
      or diag _evidence($k);
    is_deeply( $nonread_argv->($k), ['/PID 618001 /F'],
        'exact argv, CommandRunner leaf: /PID 618001 /F alone, no /T, no /IM, no extra pid' )
      or diag _evidence($k);

    # The real gate, control: token exact at TERM and again at
    # KILL, so refusing everyone cannot pass. TERM carries no
    # force flag; KILL is the exact pid forced, alone.
    my $c = $gate_run->( 'exact', 'realgateexact' );
    is( $c->{result}, '1/0',
        'real gate control: proven worker stopped clean, record consumed' )
      or diag _evidence($c);
    is_deeply( $nonread_argv->($c),
        [ '/PID 618001', '/PID 618001 /F' ],
        'real gate control argv: TERM unforced, then /PID 618001 /F alone' )
      or diag _evidence($c);
    ok( ( () = $c->{invoked} =~ /Get-CimInstance Win32_Process/g ) >= 2,
        'real gate control premise: the holder was re-read, not judged once at entry' )
      or diag _evidence($c);

    # Recycled before KILL: the worker ends on the TERM and a
    # stranger (ticks 999999) holds the pid through the grace.
    # Only the real recheck before KILL spares it; a bare kill
    # on the entry proof logs /F here and reds.
    my $r = $gate_run->( 'recycled', 'realgaterecycled' );
    is( $r->{result}, '1/0',
        'real gate recycled: proven gone, record consumed, never a survivor' )
      or diag _evidence($r);
    is_deeply( $nonread_argv->($r), ['/PID 618001'],
        'real gate recycled: the stranger unsignalled, no KILL call at all' )
      or diag _evidence($r);
    ok( ( () = $r->{invoked} =~ /Get-CimInstance Win32_Process/g ) >= 2,
        'real gate recycled premise: identity re-read after the grace' )
      or diag _evidence($r);

    # Unrecorded and ambiguous: no token, and a token exact in
    # another runtime's scope. Neither proves anybody.
    for my $case ( [ notoken => 'no recorded token' ],
                   [ otherscope => 'token exact, another runtime scope' ] ) {
        my ( $shape, $name ) = @{$case};
        my $u = $gate_run->( $shape, 'realgateexact' );
        is( $u->{result}, '0/1',
            "real gate, $name: unclean, record left standing" )
          or diag _evidence($u);
        is_deeply( $nonread_argv->($u), [],
            "real gate, $name: nobody signalled" )
          or diag _evidence($u);
    }

    # Legacy: a record from before kinds and scope fields,
    # judged by its file and its exact token (the product's
    # stated contract), still through the whole real gate.
    my $l = $gate_run->( 'legacy', 'realgateexact' );
    is( $l->{result}, '1/0',
        'real gate legacy: kindless, scopeless, token exact, stopped clean' )
      or diag _evidence($l);
    is_deeply( $nonread_argv->($l),
        [ '/PID 618001', '/PID 618001 /F' ],
        'real gate legacy argv: exact pid only, never a tree' )
      or diag _evidence($l);

    # One real-proof leaf beside ajax: the collector tree with
    # the real _signal_proof_holds (the coltree driver restores
    # it). Proven descendant and root, exact argv each; then
    # the listing names the root in another generation while
    # its direct CIM identity still answers, and nobody - root
    # or child - is touched.
    my $t = _run( 'coltree', FAKE618_MODE => 'treeok', FAKE618_DEADLINE => 30 );
    is( $t->{result}, '0/-/618002',
        'real-proof leaf control: proven descendant sent, root clean' )
      or diag _evidence($t);
    is_deeply( $nonread_argv->($t),
        [ '/PID 618002 /F', '/PID 618001 /F' ],
        'real-proof leaf argv: descendant then root, /PID <pid> /F each, no /T' )
      or diag _evidence($t);

    # The control's own negative, so its premise carries
    # weight: the same listing, root and child alike, but
    # the child ends in the window after it and its number
    # is reissued, so every later CIM road names another
    # holder's ticks. Only the live holder read at the send
    # can tell the two cells apart - a road that signals on
    # the saved row alone taskkills the stranger here and
    # reds on verdict and argv, and a fake that never staged
    # the race reds on the premise. The root, still proven
    # whole, is sent either way.
    unlink $state, "$state.childgone";
    my $y = _run( 'coltree', FAKE618_MODE => 'treechildrecycled',
        FAKE618_DEADLINE => 30, FAKE618_STATE => $state );
    ok( ( grep { /Win32_Process/ && !/-Filter/ } split /\n/, $y->{invoked} )
          && -f $state,
        'real-proof leaf child recycled premise: the listing really ran and the race was staged after it' )
      or diag _evidence($y);
    is( $y->{result}, '0/618002/-',
        'real-proof leaf child recycled: descendant refused by name, root clean' )
      or diag _evidence($y);
    is_deeply( $nonread_argv->($y), ['/PID 618001 /F'],
        'real-proof leaf child recycled: the stranger unsignalled, root alone sent' )
      or diag _evidence($y);
    my $x = _run( 'coltree', FAKE618_MODE => 'treerecycled',
        FAKE618_DEADLINE => 30 );
    like( $x->{result} || '', qr/\A1\//,
        'real-proof leaf recycled: root refused over a listing naming another generation' )
      or diag _evidence($x);
    is_deeply( $nonread_argv->($x), [],
        'real-proof leaf recycled: stranger and its child unsignalled' )
      or diag _evidence($x);

    # The leaf proof's own negative (Ruth re-check, item 3):
    # treerecycled above early-returns at the listing
    # generation, before _signal_proof_holds ever runs, so
    # a proof mutated to always hold greened both cells.
    # Here the listing agrees whole - root in the captured
    # generation, descendant bound under it - and only the
    # direct CIM identity refuses: this loop's worker argv
    # and scope under another generation's ticks, so the
    # token exactness inside the real proof is the one
    # thing sparing root and child. A proof that always
    # holds taskkills both and reds on verdict and argv.
    my $d = _run( 'coltree', FAKE618_MODE => 'treedirect',
        FAKE618_DEADLINE => 30 );
    ok( ( grep { /Win32_Process/ && !/-Filter/ } split /\n/, $d->{invoked} )
          && ( grep { /-Filter/ } split /\n/, $d->{invoked} ),
        'real-proof leaf direct premise: the agreeing listing and the direct identity read both really ran' )
      or diag _evidence($d);
    is( $d->{result}, '1/-/-',
        'real-proof leaf direct: root refused at the leaf proof, no descendant proven or sent' )
      or diag _evidence($d);
    is_deeply( $nonread_argv->($d), [],
        'real-proof leaf direct: nobody signalled, root or child, in any spelling' )
      or diag _evidence($d);

    # Every logged pid dead, not the first of one road: a hung
    # send, a hung table scan and a hung collector leaf. The
    # fake hangs 20 seconds, so an abandoned child is still
    # live to be caught; a short settle covers the reap only.
    for my $cell (qw(send tree collector)) {
        my $h = _run( $cell, FAKE618_MODE => 'hang', FAKE618_DEADLINE => 4 );
        my @pids = $h->{invoked} =~ /^PID=(\d+)/gm;
        ok( @pids >= 1, "hung $cell premise: fake really ran, pids logged" )
          or diag _evidence($h);
        my $until = time() + 2;
        sleep 0.05 while grep { kill 0, $_ } @pids and time() < $until;
        my @live = grep { kill 0, $_ } @pids;
        is_deeply( \@live, [],
            "hung $cell: every logged pid dead after the bound, none leaked" )
          or diag _evidence($h);
    }
}

# Generic ps failure (Ruth fault 7). The shape cells above read
# exit 1, empty stdout as gone whatever stderr says, access
# spellings aside - so a ps that could not read the kernel
# table at all, naming no pid and no access refusal, is
# laundered to dead and a stop cleans over a holder nobody
# saw. PRODUCT FAULT NAMED, for Henrik and Ryan's ruling: this
# reds the current shape contract on purpose. The gone cells
# keep their ground (stderr naming the pid: no such process,
# pid too large); a failure to look must refuse as unknown.
SKIP: {
skip 'POSIX ps identity failure readers; native Windows process identity is tested separately', 6
  if $win;
for my $case (
    [ 'pspidcreation', 'collector creation time' ],
    [ 'pspidcoltitle', 'collector title' ],
    [ 'pspidrttitle',  'runtime title' ],
  )
{
    my ( $cell, $name ) = @{$case};
    my $r = _run( $cell, FAKE618_MODE => 'pskernel', FAKE618_DEADLINE => 30 );
    like( $r->{invoked}, qr/-p 444444/,
        "generic ps failure, $name premise: the per-pid ps really ran" );
    ok( $r->{finished} && ( $r->{result} || '' ) eq 'die'
          && $r->{text} =~ /unknown|refus|scan failed/i,
        "generic ps failure, $name: could not read kernel table refuses as unknown, never dead" )
      or diag "finished=$r->{finished} text=$r->{text}";
}
}

SKIP: {
    skip 'missing ps exec uses a POSIX system failure shape', 2 if $win;
    my $r = _run( 'pspidcreation', FAKE618_MODE => 'psmissing',
        FAKE618_DEADLINE => 30 );
    is( $r->{invoked}, '',
        'missing ps premise: the creation-time query cannot reach the fake command' );
    ok( $r->{finished} && ( $r->{result} || '' ) eq 'die'
          && $r->{text} =~ /collector process creation time scan failed with exit code 127/,
        'missing ps command: creation-time identity refuses instead of accepting the missing-command fall-through' )
      or diag "finished=$r->{finished} text=$r->{text}";
}

# The real Windows roads, MSWin32 only, the product's own
# (Ruth re-check, item 4). The cell this replaces copied the
# CIM script and spawned System32 paths it built itself, so
# a typo in the product script or a resolver answering
# nothing greened it whole: the product resolvers,
# _windows_process_tree_rows and _send_signal never ran
# unstubbed. Here nothing is stubbed and nothing copied.
# The resolvers must answer real files outside the fake bin
# (the fake rides only the drivers' local PATH, never this
# process's); the full listing and the one-pid -Filter
# listing must each name this test's own sleeper, in one
# generation; a real listing naming that sleeper under a
# captured generation that is not its own must refuse the
# tree whole, by the listing warning itself, so an identity
# refusal over a listing that never answered cannot stand
# in for it; and _send_signal KILL ends the sleeper. Safe
# by construction: the only pid ever sent anything is the
# sleeper spawned here, sent only while it stands this
# process's own unreaped child, whose number cannot have
# been reissued, and cleanup kills that same unreaped child
# alone. Named bound, not staged: the taskkill not-found
# leaf shape. Sending to a reaped pid to hear it could land
# on a stranger the number was reissued to, so no real cell
# may ask; the gone judgement below is the product filtered
# listing naming nobody in the sleeper's generation.
# A second named bound: no stop deadline stands here, so
# each product command rides the production per-command
# bound alone; a cold PowerShell slower than that bound
# reds by name rather than being given a wider test clock.
SKIP: {
    skip 'real Windows product roads: MSWin32 only', 10 if !$win;
    require Developer::Dashboard::RuntimeManager;
    require Developer::Dashboard::CollectorRunner;
    my $rt618 = bless {}, 'Developer::Dashboard::RuntimeManager';
    my $norm618 = sub {
        my ($path) = @_;
        $path = defined $path ? lc $path : '';
        $path =~ s{\\}{/}g;
        $path };
    my $ps618 =
      Developer::Dashboard::RuntimeManager::_powershell_command();
    my $tk618 = Developer::Dashboard::RuntimeManager::_taskkill_command();
    ok( length $ps618 && -f $ps618 && length $tk618 && -f $tk618
          && index( $norm618->($ps618), $norm618->($fakebin) ) < 0
          && index( $norm618->($tk618), $norm618->($fakebin) ) < 0,
        'real Windows resolvers: PowerShell and taskkill are real files, never the fake' )
      or diag "powershell=[$ps618] taskkill=[$tk618] fakebin=[$fakebin]";
    # Jenkins 1343: the stubbed cells judge the caller, never
    # the resolver itself - a seam answering the bare name
    # would green every one of them and leave production on
    # CreateProcess. Here nothing is stubbed, so the real
    # resolver must answer a real file outside the fake bin,
    # as PowerShell and taskkill do above.
    my $ns_code618 =
         Developer::Dashboard::RuntimeManager->can('_netstat_command')
      || Developer::Dashboard::ProcessSupervision->can('_netstat_command');
    my $ns618 = $ns_code618 ? $ns_code618->() : '';
    $ns618 = '' if !defined $ns618;
    ok( length $ns618 && -f $ns618
          && $ns618 =~ m{[/\\]netstat(?:\.exe|\.bat)?\z}i
          && index( $norm618->($ns618), $norm618->($fakebin) ) < 0,
        'real Windows resolvers: netstat is a real netstat file by name, never the bare name, the fake, or another tool' )
      or diag "netstat=[$ns618] fakebin=[$fakebin]";

    # Faye attack: the two resolver patterns beside this
    # one differ exactly where nothing resolves.
    # _powershell_command answers the empty string, while
    # _taskkill_command answers the bare name. A
    # taskkill-pattern copy greens every stubbed cell (the
    # empty answer is stubbed in there) and the standing
    # real cell above (System32 stands), yet where netstat
    # is truly absent it hands the bare name to the bounded
    # road, whose MSWin32 spawn failure is a silent 127,
    # so the unknown-scan refusal dies inside a stop
    # instead of the PowerShell fallthrough. PATH cleaned
    # to a directory that does not stand and every
    # system-root spelling pointed at the same absence,
    # the real resolver must answer the empty string
    # exact - the PowerShell contract. No resolver at all
    # answers a named sentinel here, never the empty
    # string, so the cell cannot green on the seam missing.
    my $absent618 = File::Spec->catdir( $fakebin, 'no-such-root-618' );
    my $ns_none618 = do {
        local $ENV{PATH}       = $absent618;
        local $ENV{SystemRoot} = $absent618;
        local $ENV{windir}     = $absent618;
        local $ENV{WINDIR}     = $absent618;
        $ns_code618 ? $ns_code618->() : 'NO-RESOLVER-618' };
    $ns_none618 = 'UNDEF-618' if !defined $ns_none618;
    ok( !-e $absent618 && $ns_none618 eq '',
        'real Windows resolvers: netstat truly absent answers the empty string exact, never the bare name' )
      or diag "netstat-absent=[$ns_none618] absent=[$absent618]";
    # 120 seconds, not the helper's 20: cold PowerShell
    # listings must never find the sleeper already ended.
    my ( $child, $cin, $cout, $cerr );
    my $spawned = eval {
        $child = open3( $cin, $cout, $cerr, $^X, '-e', 'sleep 120' );
        close $cin;
        1 };
    my $spawn_err = $@ || '';
    my $row618 = sub {
        my ($rows) = @_;
        return undef if ref $rows ne 'ARRAY' || !$child;
        my ($row) = grep { $_->{pid} == $child } @{$rows};
        $row };
    my $full = $spawned ? eval { $rt618->_windows_process_tree_rows } : undef;
    my $full_err = $@ || '';
    my $mine = $row618->($full);
    ok( $mine && $mine->{ppid} =~ /\A\d+\z/
          && $mine->{started} =~ /\A\d+\z/,
        'real Windows listing: the product full CIM listing names the own sleeper, ppid and ticks' )
      or diag "spawn_err=[$spawn_err] err=[$full_err] child="
      . ( $child || 'undef' ) . ' rows='
      . ( ref $full eq 'ARRAY' ? scalar @{$full} : 'undef' );
    my $started = $mine ? $mine->{started} : '';
    my $one = $spawned
      ? eval { $rt618->_windows_process_tree_rows($child) } : undef;
    my $one_err = $@ || '';
    my $only = $row618->($one);
    ok( ref $one eq 'ARRAY' && @{$one} == 1 && $only
          && $started =~ /\A\d+\z/ && $only->{started} eq $started,
        'real Windows listing: the product -Filter listing answers the sleeper alone, same generation' )
      or diag "err=[$one_err] started=[$started] rows="
      . ( ref $one eq 'ARRAY' ? scalar @{$one} : 'undef' );
    # One digit longer than the real ticks is a generation
    # the sleeper cannot stand in, whatever the clock does.
    my @warned;
    my $verdict = $spawned ? eval {
        local $SIG{__WARN__} = sub { push @warned, @_ };
        my $cr618 = bless {}, 'Developer::Dashboard::CollectorRunner';
        $cr618->_taskkill_verified_worker( $child,
            { ticks => ( $started =~ /\A\d+\z/ ? $started . '9' : '618999999' ) },
            { name => 'x618', loop_pid => $$ } ) } : undef;
    my $verdict_err = $@ || '';
    ok( ref $verdict eq 'HASH' && $verdict->{root_refused}
          && ref $verdict->{proven} eq 'ARRAY' && ref $verdict->{proven} eq 'ARRAY' && !@{ $verdict->{proven} }
          && ( grep { /tree listing names it in another generation/ } @warned ),
        'real Windows generation refusal: a real listing in another generation refuses the tree whole' )
      or diag "err=[$verdict_err] warned=[@warned]";
    my $standing = $spawned && waitpid( $child, WNOHANG ) == 0;
    ok( $standing,
        'real Windows generation refusal: the sleeper still stands, nobody signalled' );
    my $sent = $standing
      ? eval { $rt618->_send_signal( 'KILL', $child ) } : 0;
    my $sent_err = $@ || '';
    is( $sent, 1,
        'real Windows send: the product _send_signal KILL ends the own sleeper' )
      or diag "err=[$sent_err]";
    my $reaped = 0;
    if ($spawned) {
        my $until = time() + 10;
        while ( time() < $until ) {
            my $w = waitpid( $child, WNOHANG );
            if ( $w == $child || $w == -1 ) { $reaped = 1; last }
            sleep 0.05;
        }
        # Cleanup, the same unreaped child alone: a failed
        # send must never leak the sleeper into the leg.
        if ( !$reaped ) { _cleanup_owned_child($child) }
    }
    ok( $reaped, 'real Windows send: the sleeper reaped inside ten seconds' );
    my $gone = $spawned
      ? eval { $rt618->_windows_process_tree_rows($child) } : 'unspawned';
    my $gone_err = $@ || '';
    my $holder = $row618->($gone);
    ok( $spawned && !$gone_err
          && ( !$holder || $holder->{started} ne $started ),
        'real Windows nobody: the product -Filter listing names nobody in the sleeper generation' )
      or diag "err=[$gone_err] started=[$started]";
}

# Hostile read f0f12dea5, item 3: hung identity read at the
# descendant send gate. Bounded and truthful means the send
# answers 0 inside the shared deadline, the
# identity fake really ran and is dead, and taskkill was
# never invoked over an identity nobody read. The answered
# control beside it proves the same gate still sends when
# the stamp reads exact, so refusing everything reds.
{
    my $r = _run( 'stampwin', FAKE618_MODE => 'hang', FAKE618_DEADLINE => 4 );
    _bounded( $r, 'stampwin hung CIM identity read', 4 );
    like( $r->{invoked}, qr/PID=/, 'stampwin premise: identity fake really ran' );
    unlike( $r->{invoked}, qr{/PID 618001},
        'stampwin hung: taskkill never invoked over an unread identity' );
    is( $r->{result}, 0, 'stampwin hung: truthful failure, nobody signalled' );
    _no_logged_pid_live( $r, 'stampwin hung CIM identity read' );
    my $s = _run( 'stampwin', FAKE618_MODE => 'hang', FAKE618_DEADLINE => -1 );
    ok( $s->{finished} && defined $s->{inside} && $s->{inside} < 2,
        'stampwin spent deadline: identity read never starts a fresh wait' )
      or diag _evidence($s);
    is( $s->{result}, 0, 'stampwin spent: truthful failure' );
    my $c = _run( 'stampwin', FAKE618_MODE => 'emit',
        FAKE618_EMIT => '123456', FAKE618_DEADLINE => 4 );
    is( $c->{result}, 1,
        'stampwin control: exact live stamp still sends' )
      or diag _evidence($c);
    like( $c->{invoked}, qr{/PID 618001},
        'stampwin control premise: taskkill reached only after the exact read' );
}
SKIP: {
    skip 'stamp ps road: procfs stands or Windows, the Mac leg decides', 6
      if $win || -d '/proc';
    my $r = _run( 'stampps', FAKE618_MODE => 'hang', FAKE618_DEADLINE => 4 );
    _bounded( $r, 'stampps hung ps identity read', 4 );
    like( $r->{invoked}, qr/PID=/, 'stampps premise: ps fake really ran' );
    unlike( $r->{invoked}, qr{/PID 618001},
        'stampps hung: taskkill never invoked over an unread identity' );
    is( $r->{result}, 0, 'stampps hung: truthful failure, nobody signalled' );
    _no_logged_pid_live( $r, 'stampps hung ps identity read' );
    my $c = _run( 'stampps', FAKE618_MODE => 'emit',
        FAKE618_EMIT => 'Thu Jan 01 00:00:00 1970', FAKE618_DEADLINE => 4 );
    is( $c->{result}, 1, 'stampps control: exact live stamp still sends' )
      or diag _evidence($c);
}

# Hostile read f0f12dea5, item 1: waitpid answering -1 after
# the bound still burns the whole grace and reap windows.
# The main loop already treats -1 as nobody; the grace loop
# and the reap loop accept only the pid itself, so a child
# ended by taskkill and answering -1 pays 0.25 plus 2
# seconds over its bound on every hung command. Staged by
# the driver override above, keyed on the product's own
# ending signal. The -1 count is the load-proof judge (once
# for down, hundreds for a burnt window); the coarse clock
# beside it still discriminates 2.25 burnt seconds. The
# controls ride the identical road with no override: a hung
# command reaped for real, and a fast command, so treating
# every wait as down or refusing the road reds.
{
    my $g = _run( 'reap618', FAKE618_MODE => 'hang',
        FAKE618_DEADLINE => 4, FAKE618_WAITPID618 => 'grace' );
    my ( $code, $minus, $seen, $tree_end, $fallback_ended ) =
      split m{/}, $g->{result} || '';
    my $ending_premise = $win ? ( $tree_end || 0 ) >= 1
      || ( $fallback_ended || 0 ) >= 1
      : ( $seen || 0 ) >= 1;
    ok( ( $minus || 0 ) >= 1 && $ending_premise,
        'reap -1 grace premise: the platform ending path ran and waitpid answered -1' )
      or diag _evidence($g);
    is( $code, 124, 'reap -1 grace: truthful timeout verdict, never success' )
      or diag _evidence($g);
    ok( defined $minus && $minus <= 3,
        'reap -1 grace: -1 is down at once, the windows are not polled out' )
      or diag _evidence($g);
    ok( $g->{finished} && defined $g->{inside} && $g->{inside} < 4,
        'reap -1 grace: answers inside the shared stop deadline' )
      or diag _evidence($g);
    _no_logged_pid_live( $g, 'reap -1 grace' );
}
SKIP: {
    skip 'stalled taskkill helper cleanup is decided by native Windows', 7
      if !$win;
    my $g = _run( 'reap618stall', FAKE618_MODE => 'hang',
        FAKE618_DEADLINE => 4, FAKE618_WAITPID618 => 'grace' );
    my ( $code, $minus, $seen, $tree_end, $fallback_ended, $helper_kill,
        $helper_wait_finished, $root_reaped_before_helper ) = split m{/},
      $g->{result} || '';
    is( $code, 124,
        'stalled taskkill helper: command still returns a truthful timeout' )
      or diag _evidence($g);
    ok( $helper_kill,
        'stalled taskkill helper: helper is terminated after its grace' )
      or diag _evidence($g);
    ok( $helper_wait_finished,
        'stalled taskkill helper: helper wait ends after termination' )
      or diag _evidence($g);
    ok( !$root_reaped_before_helper,
        'stalled taskkill helper: command root stays unreaped until helper cleanup ends' )
      or diag _evidence($g);
    ok( $fallback_ended,
        'stalled taskkill helper: native fallback ends and reaps original child' )
      or diag _evidence($g);
    ok( $g->{finished} && defined $g->{inside} && $g->{inside} < 4,
        'stalled taskkill helper: stop completes inside the shared deadline' )
      or diag _evidence($g);
    _no_logged_pid_live( $g, 'stalled taskkill helper cleanup' );
}
SKIP: {
    skip 'unconfirmed taskkill helper fallback is decided by native Windows', 6
      if !$win;
    my $g = _run( 'reap618stalledhelper', FAKE618_MODE => 'hang',
        FAKE618_DEADLINE => 4, FAKE618_WAITPID618 => 'stalled-helper' );
    my ( $code, $helper_kill, $native_fallback, $helper_wait_stalled ) =
      split m{/}, $g->{result} || '';
    is( $code, 124,
        'unconfirmed taskkill helper: command still returns a truthful timeout' )
      or diag _evidence($g);
    ok( $helper_wait_stalled,
        'unconfirmed taskkill helper premise: waitpid never confirms helper reap' )
      or diag _evidence($g);
    ok( $helper_kill,
        'unconfirmed taskkill helper: helper receives its bounded termination' )
      or diag _evidence($g);
    ok( $native_fallback,
        'unconfirmed taskkill helper: native fallback signals the command root once' )
      or diag _evidence($g);
    ok( $g->{finished} && defined $g->{inside} && $g->{inside} < 4.25,
        'unconfirmed taskkill helper: stop returns within the shared deadline with scheduling allowance' )
      or diag _evidence($g);
    _no_logged_pid_live( $g, 'unconfirmed taskkill helper fallback' );
}
SKIP: {
    skip 'reap -1 reap shape: Windows sends one tree end, no TERM then KILL pair to stage it', 5
      if $win;
    my $r = _run( 'reap618', FAKE618_MODE => 'hang',
        FAKE618_DEADLINE => 4, FAKE618_WAITPID618 => 'reap' );
    my ( $code, $minus, $seen ) = split m{/}, $r->{result} || '';
    ok( ( $minus || 0 ) >= 1 && ( $seen || 0 ) >= 1,
        'reap -1 reap premise: KILL was sent and waitpid really answered -1' )
      or diag _evidence($r);
    is( $code, 124, 'reap -1 reap: truthful timeout verdict' )
      or diag _evidence($r);
    ok( defined $minus && $minus <= 3,
        'reap -1 reap: -1 ends the reap wait at once, not after its 2 seconds' )
      or diag _evidence($r);
    ok( $r->{finished} && defined $r->{inside} && $r->{inside} < 4,
        'reap -1 reap: answers inside the shared stop deadline' )
      or diag _evidence($r);
    _no_logged_pid_live( $r, 'reap -1 reap' );
}
{
    my $c = _run( 'reap618', FAKE618_MODE => 'hang', FAKE618_DEADLINE => 4 );
    my ($code) = split m{/}, $c->{result} || '';
    is( $code, 124,
        'reap control: a hung command reaped for real still answers 124' )
      or diag _evidence($c);
    # Timing POSIX only: this cell stubs the Windows tree
    # ender to a bare kill, and Jenkins 1291 proved that
    # kill alone may never land a real reap there, so a
    # Windows clock here would judge the stub, not the road.
    # The 124 above and the override cells stand on both.
    SKIP: {
        skip 'reap control clock: stubbed Windows tree end, POSIX decides', 1
          if $win;
        ok( $c->{finished} && defined $c->{inside} && $c->{inside} < 3.0,
            'reap control: the real reap lands inside bound plus grace' )
          or diag _evidence($c);
    }
    my $f = _run( 'reap618', FAKE618_MODE => 'ok', FAKE618_DEADLINE => 4 );
    my ($fast) = split m{/}, $f->{result} || '';
    is( $fast, 0, 'reap control: a fast command still answers its own success' )
      or diag _evidence($f);
}

# Hostile read f0f12dea5, item 2: the Windows census must
# reach PowerShell through the resolver, never the bare
# name. Simulated Windows on POSIX, as the argv cells are:
# on a real Windows leg an empty PATH still leaves
# CreateProcess its system directories, so the bare name
# could find a real PowerShell and the cell would judge
# the leg, not the spelling. A skip is not a pass; the
# real leg's own census stands in slice B.
SKIP: {
    skip 'census resolver: real Windows CreateProcess searches system directories, the simulated leg decides the spelling', 6
      if $win;
    my $r = _run( 'censusresolver', FAKE618_MODE => 'rows',
        FAKE618_DEADLINE => 4 );
    like( $r->{result} || '', qr{\A0/},
        'census resolver premise: no bare powershell stands on PATH' )
      or diag _evidence($r);
    is( $r->{result}, '0/1/618001/1/123456',
        'census resolver: the resolved PowerShell answers the exact census row' )
      or diag _evidence($r);
    like( $r->{invoked}, qr/Get-CimInstance/,
        'census resolver: the resolved fake really ran the CIM listing' )
      or diag _evidence($r);
    my $e = _run( 'censusresolver', FAKE618_MODE => 'rows',
        FAKE618_DEADLINE => 4, FAKE618_RESOLVER => 'empty' );
    is( $e->{result}, '1/undef',
        'census resolver empty: no resolved PowerShell is unknown over a bare decoy, never nobody' )
      or diag _evidence($e);
    is( $e->{invoked}, '',
        'census resolver empty: nothing was run over an empty resolution' )
      or diag _evidence($e);
    ok( $e->{finished} && defined $e->{inside} && $e->{inside} < 2,
        'census resolver empty: unknown answers fast, no wait burnt' )
      or diag _evidence($e);
}

SKIP: {
    skip 'stamp resolver: real Windows CreateProcess searches system directories, simulated leg decides spelling', 6
      if $win;
    my $r = _run( 'stampresolver', FAKE618_MODE => 'emit',
        FAKE618_EMIT => '123456', FAKE618_DEADLINE => 4 );
    like( $r->{result} || '', qr{\A0/},
        'stamp resolver premise: no bare powershell on PATH' )
      or diag _evidence($r);
    is( $r->{result}, '0/1',
        'stamp resolver: resolved PowerShell exact stamp sends' )
      or diag _evidence($r);
    like( $r->{invoked}, qr/Get-CimInstance/,
        'stamp resolver: resolved fake really ran CIM read' )
      or diag _evidence($r);
    my $e = _run( 'stampresolver', FAKE618_MODE => 'emit',
        FAKE618_EMIT => '123456', FAKE618_DEADLINE => 4,
        FAKE618_RESOLVER => 'empty' );
    is( $e->{result}, '1/0',
        'stamp resolver empty: unknown over bare decoy, nobody signalled' )
      or diag _evidence($e);
    is( $e->{invoked}, '',
        'stamp resolver empty: nothing run over empty resolution' )
      or diag _evidence($e);
    ok( $e->{finished} && defined $e->{inside} && $e->{inside} < 2,
        'stamp resolver empty: unknown answers fast' )
      or diag _evidence($e);
}

# NETSTAT-RESOLVER-618. Jenkins 1343, Windows, t/1203 tests
# 69-71: the hung netstat cell answered inside 0.03 seconds
# with RESULT=0 and the fake never ran, because
# _listener_pids_for_port_via_netstat hands the bare name
# 'netstat' to the bounded road and CreateProcess finds
# System32 netstat.exe before PATH, where a .bat fake is
# invisible to it in any case. So the hung, error, 127 and
# no-match netstat cells - portscanwinall and netcount later
# in the file among them - were unjudgeable on the one leg
# the road exists for: a real scan of a free port answered
# every staged shape. The seam pinned is _netstat_command
# alone, the _taskkill_command and _powershell_command
# pattern, stubbed in the driver's common stubs wherever
# the product provides it, so those standing cells judge
# the staged fake once it exists; the leak judgement stands
# in the hung census cell above and is not re-pinned here.
# These cells judge the spelling itself, red on POSIX too:
# PATH cleaned to /nonexistent618 names no netstat, so the
# bare name cannot run there and only the resolver can
# reach the fake, where on a real Windows leg the bare name
# still finds System32 and the exact fake pid beside the
# fake's own invoked log tells the two apart. That is why
# this section does not skip Windows as censusresolver and
# stampresolver do: their nobody shapes could not tell a
# real PowerShell from the fake, and a LISTENING line
# naming 618001 on the judged port can. Empty resolution is
# the tool absent, not unknown: netstat stands beside the
# PowerShell fallback exactly as lsof stands beside proc,
# so an empty answer falls through to that fallback and
# lets it answer, never a refusal invented over a road
# that could have looked, and never the bare name run
# behind the resolver's back. Named bound: the controls
# answer nobody today by the bare name's absence as well as
# by the fake's own bytes once the seam exists, so they
# fence an invented listener and a widened parser in the
# set whole, beside the listener pin that proves the fake
# ran, and neither is claimed alone.
# Second named bound: the empty decoy discriminates on
# POSIX, where a bare fallback runs it; on a real Windows
# leg CreateProcess reaches System32 before PATH, so there
# the empty cell judges the fallthrough and the PowerShell
# answer, and the POSIX leg decides the bare spelling.
{
    my $netfake618 = File::Spec->catfile( $fakebin,
        $win ? 'netstat.bat' : 'netstat' );
    ok( -f $netfake618,
        'netstat resolver premise: the fake netstat copy stands beside the taskkill fake' )
      or diag "fake=[$netfake618]";
    my $none = _run( 'netstatresolver', FAKE618_MODE => 'ok',
        FAKE618_DEADLINE => 30 );
    is( $none->{result}, '0/none',
        'netstat resolver control: a fast empty scan, exit 0, is still nobody' )
      or diag _evidence($none);
    my $est = _run( 'netstatresolver', FAKE618_MODE => 'emit',
        FAKE618_DEADLINE => 30,
        FAKE618_EMIT =>
          'TCP 127.0.0.1:61987 127.0.0.1:61800 ESTABLISHED 618001' );
    is( $est->{result}, '0/none',
        'netstat resolver control: an ESTABLISHED row on the judged port is no listener' )
      or diag _evidence($est);
    my $r = _run( 'netstatresolver', FAKE618_MODE => 'emit',
        FAKE618_DEADLINE => 30,
        FAKE618_EMIT =>
          'TCP 127.0.0.1:61987 0.0.0.0:0 LISTENING 618001' );
    like( $r->{result} || '', qr{\A0/},
        'netstat resolver premise: no bare netstat stands on PATH' )
      or diag _evidence($r);
    is( $r->{result}, '0/618001',
        'netstat resolver: the resolved netstat answers the exact listener pid' )
      or diag _evidence($r);
    like( $r->{invoked}, qr/PID=\d+ -ano\b/,
        'netstat resolver: the resolved fake really ran, -ano in its own log' )
      or diag _evidence($r);
    # nethang, not hang: with PATH cleaned the shell fake's
    # bare sleep cannot run either, so a fake that died at
    # its own exec would refuse fast and green a hung cell
    # that never hung. The mode sleeps by absolute path, the
    # deadline stands far away, and only the per-command
    # bound's own 124 can refuse here.
    my $h = _run( 'netstatresolver', FAKE618_MODE => 'nethang',
        FAKE618_DEADLINE => 30, FAKE618_PERCOMMAND => 1 );
    ok( $h->{finished} && _named_die($h),
        'netstat resolver hung: a hung resolved netstat refuses by name, never nobody' )
      or diag _evidence($h);
    like( $h->{invoked}, qr/PID=\d+ -ano\b/,
        'netstat resolver hung premise: the hung fake really ran' )
      or diag _evidence($h);
    _bounded( $h, 'netstat resolver hung, per-command bound' );
    my $e = _run( 'netstatresolver', FAKE618_MODE => 'netempty',
        FAKE618_DEADLINE => 30, FAKE618_RESOLVER => 'empty' );
    like( $e->{result} || '', qr{\A1/},
        'netstat resolver empty premise: a bare netstat decoy stands on PATH' )
      or diag _evidence($e);
    is( $e->{result}, '1/618002',
        'netstat resolver empty: no resolved netstat falls through and PowerShell answers, never the decoy or a refusal' )
      or diag _evidence($e);
    like( $e->{invoked}, qr/Get-NetTCPConnection/,
        'netstat resolver empty: the PowerShell fallback really ran' )
      or diag _evidence($e);
    unlike( $e->{invoked}, qr/-ano/,
        'netstat resolver empty: no netstat was run over an empty resolution' )
      or diag _evidence($e);
}

# Q 4990805679 (PR647, 7b4b8805d6): the recorded census
# answers 0 where no listing stands and stop_web discards
# it. Staged both ways with a real worker live at the census
# and a real out-of-group child, the worker dying in the
# sweeps: persistent no listing, and listing lost at the
# census then back for the cash-out. Unknown refuses (618
# ACs, safety only): a stop that never censused a live
# recorded worker may read clean only with the child dealt
# with and gone, never over it standing with the records
# consumed. Boundaries beside them: the listing working
# throughout deals with the child clean, and a worker
# already dead at the census carrying nothing retained
# stops clean with no listing ever - a fix refusing every
# failed census leaves that record unclean for ever on a
# no-procfs host, and reds here.
SKIP: {
    skip 'real out-of-group child: POSIX shape, no setsid on Windows', 4 if $win;
    my $d = _run( 'ajaxcensusdead', FAKE618_MODE => 'realps',
        FAKE618_DEADLINE => 30 );
    is( $d->{result}, 'undef/0/1/0/1/0/0/1',
        'ajax census boundary: dead at the census, nothing retained, no listing ever, still clean and consumed' )
      or diag "text=$d->{text}";
    my $r = _run( 'ajaxcensuslost', FAKE618_MODE => 'realps',
        FAKE618_DEADLINE => 30 );
    like( $r->{result} || '', qr/\A(?:die|0|undef)\/\d\/\d\/\d\/1\/\d\/\d\/\d\z/,
        'ajax census lost premise: worker live at the census, real out-of-group child' )
      or diag "text=$r->{text}";
    ok( $r->{finished}
          && ( $r->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/1\/1\/\d\/1\/1\z/,
        'ajax census lost: no listing through census and cash-out refuses loud with records kept and the unproven child alive, never clean, never signalled' )
      or diag "finished=$r->{finished} text=$r->{text}";
    ok( ( $r->{result} || '' ) =~ /\Aundef\//
          || ( $r->{text} =~ /ajax|census|listing/i
            && $r->{text} =~ /unknown|unproven|standing|not proven|refus|listing|left|incomplete|unjudged/i ),
        'ajax census lost: a refusal names the census or ajax and why' )
      or diag "text=$r->{text}";
}
SKIP: {
    skip 'real procfs listing lost and back: procfs POSIX decides, no listing to restore elsewhere', 5
      if $win || !-d '/proc';
    my $c = _run( 'ajaxcensuscontrol', FAKE618_MODE => 'realps',
        FAKE618_DEADLINE => 30 );
    is( $c->{result}, 'undef/0/1/0/1/0/0/1',
        'ajax census control: listing throughout, census retains the out-of-group child, cash-out deals with it, clean' )
      or diag "text=$c->{text}";
    my $r = _run( 'ajaxcensusback', FAKE618_MODE => 'realps',
        FAKE618_DEADLINE => 30 );
    like( $r->{result} || '', qr/\A(?:die|0|undef)\/\d\/\d\/\d\/1\/\d\/\d\/\d\z/,
        'ajax census back premise: worker live at the census, real out-of-group child, real token' )
      or diag "text=$r->{text}";
    ok( $r->{finished}
          && ( $r->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/1\/1\/\d\/1\/1\z/,
        'ajax census back: listing lost at the census, back for the cash-out, refuses loud with records kept and the unproven child alive, never clean, never signalled' )
      or diag "finished=$r->{finished} text=$r->{text}";
    ok( ( $r->{result} || '' ) =~ /\Aundef\//
          || ( $r->{text} =~ /ajax|census|listing/i
            && $r->{text} =~ /unknown|unproven|standing|not proven|refus|listing|left|incomplete|unjudged/i ),
        'ajax census back: a refusal names the census or ajax and why' )
      or diag "text=$r->{text}";
    ok( $r->{finished} && defined $r->{inside} && $r->{inside} < 20,
        'ajax census back: answered inside the driver bound, never a hang' );
}

# Hostile delta b79d7301: latch persistence and clear road.
# persist: same object, in-memory latch deleted, listing
# back, worker dead - only the record can refuse. clear:
# latched live worker, listing back names its ppid child,
# stop deals with both clean. gone: child since gone but
# unknowable - safety refuses, never invents clean. orphan:
# child orphaned (reparented, own session) inside the
# unlisted window while the worker stands live; a later
# listing of the live worker cannot name it, so clearing
# the latch there reads clean over a child no census ever
# named - the exact unknown 618 refuses.
SKIP: {
    skip 'latch roads: procfs POSIX decides', 6 if $win || !-d '/proc';
    my $r = _run( 'ajaxcensuspersist', FAKE618_MODE => 'realps', FAKE618_DEADLINE => 30 );
    ok( $r->{finished} && ( $r->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/1\/1\/\d\/1\/1\z/,
        'ajax latch persist: in-memory latch deleted, listing back, dead worker - record latch refuses, kept, child unsignalled' )
      or diag "result=$r->{result} text=$r->{text}";
    my $c = _run( 'ajaxcensusclear', FAKE618_MODE => 'realps', FAKE618_DEADLINE => 30 );
    ok( $c->{finished} && ( $c->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/\d\/1\/\d\/1\/1\z/,
        'ajax latch clear: live listing cannot prove the unlisted window whole (orphan indistinguishable), safety-only refuses with record kept' )
      or diag "result=$c->{result} text=$c->{text}";
    my $g = _run( 'ajaxcensusgone', FAKE618_MODE => 'realps', FAKE618_DEADLINE => 30 );
    ok( $g->{finished} && ( $g->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/0\/1\/0\/1\/1\z/,
        'ajax latch gone: child gone but unknowable, safety refuses with record kept, never invented clean' )
      or diag "result=$g->{result} text=$g->{text}";
    my $o = _run( 'ajaxcensusorphan', FAKE618_MODE => 'realps', FAKE618_DEADLINE => 30 );
    ok( $o->{finished} && ( $o->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/1\/1\/\d\/1\/1\z/,
        'ajax latch orphan: orphan row present reparented, refuses loud with record kept and orphan alive, no unproven signal, never clean' )
      or diag "result=$o->{result} text=$o->{text}";
    my $a = _run( 'ajaxcensusadmit', FAKE618_MODE => 'realps', FAKE618_DEADLINE => 30 );
    ok( $a->{finished} && ( $a->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/1\/1\/\d\/1\/1\z/,
        'ajax latch admit: third clear site keeps the latch, cash-out refuses loud, record kept, orphan alive' )
      or diag "result=$a->{result} text=$a->{text}";
    my $n = _run( 'ajaxcensussuccessor', FAKE618_MODE => 'realps', FAKE618_DEADLINE => 30 );
    ok( $n->{finished} && ( $n->{result} || '' ) =~ /\A(?:die|0)\/1\/0\/1\/1\/\d\/1\/1\z/,
        'ajax latch successor: old latched record refuses loud and kept, new worker dealt with and its record consumed, not poisoned' )
      or diag "result=$n->{result} text=$n->{text}";
}

# Review pins: import-independent fractional sleep and injectable sleep,
# explicit resolver fall-through, record-lock serialization, group cleanup after root reap,
# all-scope restart survivor reporting, supervisor survival, and listener
# close on a WebSocket deadline failure.
{
    my $r = _run('helperedges', FAKE618_MODE => 'ok');
    my ( $elapsed, $fallthrough, $seam_called, $seam_seconds, $seam_result ) =
      split m{/}, $r->{result} || '';
    ok(defined $elapsed && $elapsed >= 0.02,
        '_charged_sleep keeps fractional precision when caller has built-in sleep')
      or diag _evidence($r);
    is($fallthrough, 1,
        '_refuse_unknown_stop_scan treats an explicit alternate-road argument as present')
      or diag _evidence($r);
    is( $seam_called, 1,
        '_charged_sleep calls the injected sleep seam when supplied' )
      or diag _evidence($r);
    ok( defined $seam_seconds && $seam_seconds > 0 && $seam_seconds <= 0.03,
        '_charged_sleep passes a positive, deadline-bounded fractional interval to the seam' )
      or diag _evidence($r);
    is( $seam_result, 7,
        '_charged_sleep returns the injected sleep seam result' )
      or diag _evidence($r);
}
{
    my $r = _run('recordlock', FAKE618_MODE => 'ok');
    is($r->{result}, '1/1/1',
        'Ajax record latch lock is held before merge read and through replacement')
      or diag _evidence($r);
}
{
    my $r = _run('recordlockdeadline', FAKE618_MODE => 'ok');
    my ($written, $elapsed) = split m{/}, $r->{result} || '';
    is($written, 0,
        'Ajax record lock refuses a write when the shared stop deadline expires')
      or diag _evidence($r);
    ok(defined $elapsed && $elapsed < 0.25,
        'Ajax record lock wait stays inside the shared stop deadline')
      or diag _evidence($r);
}
{
    my $r = _run('winredirect', FAKE618_MODE => 'ok');
    is($r->{result}, 0,
        'Windows taskkill output redirection does not create a cwd file named 1')
      or diag _evidence($r);
}
SKIP: {
    skip 'POSIX process-group descendant ignores TERM; Windows uses taskkill tree', 3 if $win;
    my $r = _run('bounded', FAKE618_MODE => 'groupterm', FAKE618_PERCOMMAND => 0.35);
    is($r->{result}, 124, 'bounded command with TERM-exiting root reports timeout');
    _no_logged_pid_live($r, 'bounded command group after root TERM exit');
    ok($r->{finished} && $r->{err} eq '',
        'bounded process-group cleanup returns without a fatal exception')
      or diag _evidence($r);
}
{
    my $r = _run('restartstanding', FAKE618_MODE => 'ok');
    is($r->{result}, '1/beta618/1/1/restarted',
        'restart_all starts only stopped collectors and returns standing entry unchanged')
      or diag _evidence($r);
}
{
    my $r = _run('restarttargetstanding', FAKE618_MODE => 'ok');
    is($r->{result}, 'beta618:restarted,alpha618:left_standing',
        'restart_target all returns each standing collector unchanged')
      or diag _evidence($r);
}
{
    my $r = _run('supervisorstanding', FAKE618_MODE => 'ok');
    is($r->{result}, '1/2/1/stopped',
        'stop_all preserves a standing supervisor result and still attempts collectors')
      or diag _evidence($r);
}
{
    my $r = _run('wsdeadline', FAKE618_MODE => 'ok', FAKE618_DEADLINE => -1);
    is($r->{result}, '1/0/1/0',
        'WebSocket companion stop failure retains the listener, running state and producers')
      or diag _evidence($r);
}

# Empty-but-defined process censuses are unknown on both entry
# paths, including a record published after the initial census.
{
    require Developer::Dashboard::RuntimeManager;
    no warnings qw(redefine once);
    my $record = {
        pid => 618001, pgid => 618001, starttime => '123456',
        file => 'record-empty-census', stored_pairs => [],
    };
    my $writes = 0;
    my $rt = bless { _ajax_census_unjudged => {} }, 'Developer::Dashboard::RuntimeManager';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_read_ajax_spawn_records = sub { ($record) };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { [] };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_write_ajax_spawn_record = sub {
        my ( $self, $rec ) = @_;
        $writes++;
        return $rec->{census_unjudged} ? 1 : 0;
    };
    local *Developer::Dashboard::RuntimeManager::_ajax_record_state = sub { 'gone' };
    local *Developer::Dashboard::RuntimeManager::_ajax_record_targets = sub { [] };
    local *Developer::Dashboard::RuntimeManager::_ajax_record_roots = sub { {} };
    local *Developer::Dashboard::RuntimeManager::_signal_ajax_record = sub { 1 };

    my $census_ok = $rt->_census_recorded_ajax_trees;
    ok( !$census_ok && $record->{census_unjudged} && $writes == 1,
        'empty initial census latches a live worker before the stop can sweep it' );

    delete $record->{census_unjudged};
    $writes = 0;
    my $seen = {};
    my ( $admitted, $rows, $failed ) =
      $rt->_admit_ajax_records_published_since( $seen, 1 );
    ok( !$admitted || !@{$admitted},
        'empty published-since census does not admit a record on an unreadable tree' );
    ok( $failed && !defined $rows && $record->{census_unjudged} && $writes == 1,
        'empty published-since census persists the live-worker latch and reports uncertainty' );
}

# Review pins for empty Windows listener output, restart selection,
# unavailable per-pid title readers, and locked record consumption.
sub Issue618RecordFiles::ajax_spawn_records_dir { return $_[0]->{dir} }
sub Issue618Config::collectors { return $_[0]->{collectors} }
{
    no warnings qw(redefine once);
    my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
    my $stderr_shape = 'Get-NetTCPConnection : No MSFT_NetTCPConnection objects found with property LocalPort';
    local $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE = time() + 2;
    local *Developer::Dashboard::RuntimeManager::_powershell_command = sub { 'powershell' };
    local *Developer::Dashboard::RuntimeManager::_bounded_system = sub {
        print STDERR "$stderr_shape\n";
        $? = 1 << 8;
        return;
    };
    my $rows;
    my $empty_error = eval { $rows = $rt->_powershell_listener_table(61987, 1); 1 };
    ok( $empty_error && ref($rows) eq 'ARRAY' && !@{$rows},
        'PowerShell specific no-listener response is an empty table' );
    $stderr_shape = 'Get-NetTCPConnection : Access to the process table was denied';
    my $failure_error = eval { $rt->_powershell_listener_table(61987, 1); 1 } ? '' : $@;
    like( $failure_error, qr/PowerShell listener scan failed with exit code 1/,
        'PowerShell listener refuses a genuine table error under an active stop deadline' );
}
{
    no warnings qw(redefine once);
    my $rt = bless {
        config => bless( {
            collectors => [
                { name => 'manual618' },
                { name => 'interval618', interval => 5 },
            ],
        }, 'Issue618Config' ),
    }, 'Developer::Dashboard::RuntimeManager';
    my @started;
    local *Developer::Dashboard::RuntimeManager::stop_all = sub {
        return {
            web_pid => undef,
            collector_results => [
                { name => 'manual618', status => 'stopped' },
                { name => 'interval618', status => 'stopped' },
            ],
        };
    };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub {
        my ( $self, %args ) = @_;
        @started = @{ $args{names} || [] };
        return map { { name => $_, pid => 618002 } } @started;
    };
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub { 618003 };
    my $result = $rt->restart_all;
    is_deeply( \@started, ['interval618'],
        'restart_all does not pass a stopped manual collector as an explicit start' );
    is( $result->{web_status}, 'restarted', 'manual restart pin keeps the web result' );
}
SKIP: {
    skip 'POSIX ps reader fixture; Windows uses native CIM and taskkill checks', 6
      if $win;
    no warnings qw(redefine once);
    local $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE = time() + 2;
    my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
    my $cr = bless {}, 'Developer::Dashboard::CollectorRunner';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_procfs_available = sub { 0 };
    local *Developer::Dashboard::CollectorRunner::is_windows = sub { 0 };
    local *Developer::Dashboard::CollectorRunner::_read_proc_file = sub { undef };
    my ( $scan_exit, $scan_stderr ) = ( 127, qq{Can't exec "ps": No such file or directory\n} );
    local *Developer::Dashboard::RuntimeManager::_bounded_system = sub {
        print STDERR $scan_stderr if length $scan_stderr;
        $? = $scan_exit << 8;
        return;
    };
    local *Developer::Dashboard::CollectorRunner::_bounded_system = sub {
        print STDERR $scan_stderr if length $scan_stderr;
        $? = $scan_exit << 8;
        return;
    };
    my $runtime_error = eval { $rt->_read_process_title(618001); 1 } ? '' : $@;
    my $collector_error = eval { $cr->_read_process_title(618001); 1 } ? '' : $@;
    like( $runtime_error, qr/process title scan failed with exit code 127/,
        'runtime title reader refuses an unavailable ps road' );
    like( $collector_error, qr/collector process title scan failed with exit code 127/,
        'collector title reader refuses an unavailable ps road' );
    $scan_exit = 1;
    $scan_stderr = '';
    my $missing_pid = 2_147_483_647;
    ok( !defined $cr->_read_process_title($missing_pid),
        'collector title lookup treats a confirmed silent missing PID as the normal absent result' );
    ok( !defined $cr->_process_creation_epoch_posix($missing_pid),
        'collector creation-time lookup treats a confirmed silent missing PID as the normal absent result' );
    my $live_title_error = eval { $cr->_read_process_title($$); 1 } ? '' : $@;
    like( $live_title_error, qr/collector process title scan failed with exit code 1/,
        'collector title lookup refuses silent ps failure while its PID is live' );
    my $live_creation_error = eval { $cr->_process_creation_epoch_posix($$); 1 } ? '' : $@;
    like( $live_creation_error, qr/collector process creation time scan failed with exit code 1/,
        'collector creation lookup refuses silent ps failure while its PID is live' );
}
SKIP: {
    skip 'POSIX recorded Ajax cash-out fixture uses getpgrp; native Windows record cells run separately', 1 if $win;
    no warnings 'redefine';
    my $dir = tempdir( CLEANUP => 1 );
    my $path = File::Spec->catfile( $dir, '618001.record' );
    my $put = sub {
        my ($text) = @_;
        open my $fh, '>', $path or die "$path: $!";
        print {$fh} $text or die "$path: $!";
        close $fh or die "$path: $!";
    };
    $put->("pid=618001\npgid=618001\nstarttime=123456\n");
    my $rt = bless {
        files => bless( { dir => $dir }, 'Issue618RecordFiles' ),
        _ajax_census_unjudged => {},
        _ajax_escape_cashout => 1,
    }, 'Developer::Dashboard::RuntimeManager';
    my $rows_calls = 0;
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        $rows_calls++;
        if ( $rows_calls == 2 ) {
            $put->("pid=618001\npgid=618001\nstarttime=123456\ncensus_unjudged=1\npair=618002:200000\n");
        }
        return [ { pid => 618001, ppid => 1, ticks => '123456', started => 123456, state => 'S' } ];
    };
    local *Developer::Dashboard::RuntimeManager::_ajax_record_state = sub { 'live' };
    local *Developer::Dashboard::RuntimeManager::_ajax_record_targets = sub { [] };
    local *Developer::Dashboard::RuntimeManager::_ajax_record_roots = sub { {} };
    local *Developer::Dashboard::RuntimeManager::_ajax_record_anything_standing = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_write_ajax_spawn_record = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_signal_ajax_record = sub { 1 };
    my $result = $rt->_terminate_recorded_ajax_trees;
    ok( !$result && -f $path,
        'cash-out reload under the record lock retains a concurrent latch and retained pair' );
}
{
    my $dir = tempdir( CLEANUP => 1 );
    my $path = File::Spec->catfile( $dir, '618003.record' );
    open my $fh, '>', $path or die "$path: $!";
    print {$fh} "pid=618003\npgid=618003\nstarttime=123458\n" or die "$path: $!";
    close $fh or die "$path: $!";
    my $rt = bless {
        files => bless( { dir => $dir }, 'Issue618RecordFiles' ),
        _ajax_census_unjudged => {},
    }, 'Developer::Dashboard::RuntimeManager';
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    my $consumed = $rt->_consume_ajax_spawn_record_if_clear(
        {
            pid => 618003, pgid => 618003, starttime => '123458',
            file => $path, stored_pairs => [ [ 618004, 200001 ] ],
        },
        sub { return 0 },
    );
    my ($persisted) = $rt->_read_ajax_spawn_records;
    ok( !$consumed && -f $path,
        'cash-out keeps a record when its clear predicate finds standing work' );
    is_deeply( $persisted->{stored_pairs}, [ [ 618004, 200001, undef ] ],
        'cash-out persists newly merged retained pairs before returning the record' );
}
{
    no warnings 'redefine';
    my $dir = tempdir( CLEANUP => 1 );
    my $path = File::Spec->catfile( $dir, '618009.record' );
    open my $fh, '>', $path or die "$path: $!";
    print {$fh} "pid=618009\npgid=618009\nstarttime=123459\n" or die "$path: $!";
    close $fh or die "$path: $!";
    my $rt = bless {
        files => bless( { dir => $dir }, 'Issue618RecordFiles' ),
        _ajax_census_unjudged => {},
    }, 'Developer::Dashboard::RuntimeManager';
    my $nested_clean;
    local *Developer::Dashboard::RuntimeManager::is_windows = sub { 0 };
    my $consumed = $rt->_consume_ajax_spawn_record_if_clear(
        {
            pid => 618009, pgid => 618009, starttime => '123459',
            file => $path, stored_pairs => [],
        },
        sub {
            $rt->{_ajax_escape_cashout} = 1;
            $nested_clean = $rt->_terminate_recorded_ajax_trees;
            return 0;
        },
    );
    ok( !$nested_clean && !$consumed && -f $path,
        'escape cash-out refuses to re-enter while this process owns a record lock' );
}
{
    no warnings 'redefine';
    my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
    my $record = {
        pid => 618010, pgid => 618010, starttime => '123460',
        file => 'record-fresh-pairs',
        stored_pairs => [ [ 618011, 200002, undef ] ],
    };
    my $scans = 0;
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub {
        $scans++;
        return [
            { pid => 618011, ppid => 1, pgid => 618011, state => 'S', started => 200002 },
        ];
    };
    local *Developer::Dashboard::RuntimeManager::_ajax_record_anything_standing = sub {
        my ( $self, $rows, $current ) = @_;
        my %seen = map { $_->{pid} => 1 } @{$rows};
        return grep { $seen{$_->[0]} } @{ $current->{stored_pairs} || [] };
    };
    my $clear = $rt->_ajax_record_clear_on_fresh_census($record);
    ok( !$clear && $scans == 1,
        'cash-out fresh census sees a concurrently retained child pair before deciding clear' );
}
{
    no warnings qw(redefine once);
    my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
    my $now = 0;
    my $sleeps = 0;
    local $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE = time() - 1;
    local *Developer::Dashboard::RuntimeManager::_runtime_monotonic_now = sub { ++$now };
    local *Developer::Dashboard::RuntimeManager::_runtime_poll_interval = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_generation_state = sub { 'same' };
    local *Developer::Dashboard::RuntimeManager::sleep = sub { $sleeps++; ++$now };
    my $confirmed = $rt->_wait_for_web_kill_confirmation( { 618012 => 'ticks=123' }, 618012 );
    ok( !$confirmed && !$sleeps && $rt->{_stop_kill_confirmation_failed},
        'post-KILL confirmation stops waiting at the shared deadline and reports the survivor' );
}
{
    package Issue618PublicationPaths;
    sub collectors_root { return $_[0]->{root} }
    package Issue618WebLockFiles;
    sub web_state { return $_[0]->{path} }
    package Issue618WebLockPaths;
    sub secure_file_permissions { return 1 }
    package Issue618RestartConfig;
    sub collectors { return $_[0]->{collectors} }
    package Issue618RestartRunner;
    sub running_loops { return () }
    sub loop_state { return undef }
    package main;
}
{
    no warnings qw(redefine once);
    my $dir = tempdir( CLEANUP => 1 );
    my $lock_path = File::Spec->catfile( $dir, '.alpha618.publication.lock' );
    open my $held, '>>', $lock_path or die "$lock_path: $!";
    flock( $held, Fcntl::LOCK_EX() ) or die "$lock_path: $!";
    my $cr = bless {
        paths => bless( { root => $dir }, 'Issue618PublicationPaths' ),
    }, 'Developer::Dashboard::CollectorRunner';
    local $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE = time() + 0.04;
    my $callback_ran = 0;
    my $before = time();
    my $locked = $cr->_with_loop_publication_lock( 'alpha618', sub { $callback_ran = 1; 1 } );
    my $elapsed = time() - $before;
    close $held or die "$lock_path: $!";
    ok( !$locked && !$callback_ran && $elapsed < 0.25,
        'collector cleanup retains files when publication lock reaches shared stop deadline' );
}
{
    no warnings qw(redefine once);
    my $dir = tempdir( CLEANUP => 1 );
    my $state_path = File::Spec->catfile( $dir, 'web-state.json' );
    my $lock_path = "$state_path.lock";
    open my $held, '>>', $lock_path or die "$lock_path: $!";
    flock( $held, Fcntl::LOCK_EX() ) or die "$lock_path: $!";
    my $rt = bless {
        files => bless( { path => $state_path }, 'Issue618WebLockFiles' ),
        paths => bless( {}, 'Issue618WebLockPaths' ),
    }, 'Developer::Dashboard::RuntimeManager';
    local $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE = time() + 0.04;
    my $before = time();
    my $error = eval { $rt->_open_web_state_lock; '' } || $@;
    my $elapsed = time() - $before;
    close $held or die "$lock_path: $!";
    like( $error, qr/web-state lock was not acquired before the shared deadline/,
        'web-state cleanup reports lock deadline and retains state' );
    ok( $elapsed < 0.25,
        'web-state lock contention cannot outlive the shared stop deadline' );
}
{
    no warnings qw(redefine once);
    my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
    my $now = 0;
    $rt->{config} = bless {
        collectors => [ { name => 'alpha618', interval => 30 } ],
    }, 'Issue618RestartConfig';
    local *Developer::Dashboard::RuntimeManager::stop_all = sub {
        return {
            web_pid => undef,
            collector_results => [
                { name => 'collector-supervisor', pid => 618900, status => 'left standing' },
                { name => 'alpha618', pid => undef, status => 'stopped' },
            ],
        };
    };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub { $now++; return () };
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub { 618901 };
    my $result = $rt->restart_all;
    my $withheld = $result->{restart_withheld} || [];
    ok( !$now && @$withheld == 1
          && $withheld->[0]{name} eq 'alpha618'
          && $withheld->[0]{status} eq 'not restarted',
        'restart reports each stopped collector withheld by a surviving supervisor' );
    local *Developer::Dashboard::RuntimeManager::restart_all = sub {
        return {
            stopped => { collectors => ['alpha618'] },
            collectors => [],
            standing_collectors => [],
            restart_withheld => [
                { name => 'alpha618', status => 'not restarted', details => 'supervisor remained live' },
            ],
            web_pid => 618904,
            web_status => 'restarted',
        };
    };
    my $target = $rt->restart_target( scope => 'all' );
    my ($target_alpha) = grep { ($_->{name} || '') eq 'alpha618' } @{ $target->{collectors} || [] };
    ok( $target_alpha && $target_alpha->{status} eq 'not restarted',
        'all-scope restart target carries withheld collector status into its result' );
}
{
    no warnings qw(redefine once);
    my $rt = bless { runner => bless( {}, 'Developer::Dashboard::CollectorRunner' ) },
      'Developer::Dashboard::RuntimeManager';
    local *Developer::Dashboard::RuntimeManager::_collector_stop_targets = sub {
        return ( { name => 'alpha618', pid => undef, state => {} } );
    };
    local *Developer::Dashboard::RuntimeManager::_remove_collector_supervisor_targets = sub {
        return { pid => 618903, status => 'left standing', details => 'supervisor survived' };
    };
    local *Developer::Dashboard::RuntimeManager::_progress_emit = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::stop_loop = sub { undef };
    my @items = $rt->_stop_collectors_work(
        names => ['alpha618'], structured => 1, record_user_stop => 0 );
    my ($supervisor) = grep { ($_->{name} || '') eq 'collector-supervisor' } @items;
    ok( $supervisor && $supervisor->{status} eq 'left standing',
        'named collector stop preserves a surviving supervisor result' );
}
{
    no warnings qw(redefine once);
    my $rt = bless { runner => bless( {}, 'Developer::Dashboard::CollectorRunner' ) },
      'Developer::Dashboard::RuntimeManager';
    local *Developer::Dashboard::RuntimeManager::_collector_stop_targets = sub {
        return ( { name => 'alpha618', pid => undef, state => {} } );
    };
    local *Developer::Dashboard::RuntimeManager::_remove_collector_supervisor_targets = sub { undef };
    local *Developer::Dashboard::RuntimeManager::_progress_emit = sub { 1 };
    local *Developer::Dashboard::CollectorRunner::stop_loop = sub {
        die "Collector 'alpha618' state-file cleanup was not confirmed; record retained\n";
    };
    my @items = $rt->_stop_collectors_work(
        names => ['alpha618'], structured => 1, record_user_stop => 0 );
    is( $items[0]{status}, 'left standing',
        'collector cleanup deadline remains an explicit unclean stop result' );
}
{
    no warnings qw(redefine once);
    my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
    my @record_flags;
    my @include_flags;
    local *Developer::Dashboard::RuntimeManager::_under_stop_ceiling = sub {
        my ( $self, $work ) = @_;
        return $work->();
    };
    local *Developer::Dashboard::RuntimeManager::_name_unproven_identity_records = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
        my ( $self, %args ) = @_;
        push @record_flags, $args{record_user_stop};
        push @include_flags, $args{include_configured};
        return ( { name => 'alpha618', status => 'stopped' } );
    };
    local *Developer::Dashboard::RuntimeManager::stop_web = sub { undef };
    $rt->stop_all;
    $rt->stop_all(structured => 1);
    is_deeply( \@record_flags, [ 0, 1 ],
        'internal restart stop collects structured results without recording a user stop' );
    is_deeply( \@include_flags, [ 1, 1 ],
        'internal and direct all-stop paths include configured idle collectors in results' );
}
{
    no warnings qw(redefine once);
    my $dir = tempdir( CLEANUP => 1 );
    my $rt = bless {
        runner => bless( {}, 'Issue618RestartRunner' ),
        paths => bless( { root => $dir }, 'Issue618PublicationPaths' ),
        config => bless( { collectors => [
            { name => 'alpha618', interval => 30 },
            { name => 'manual618', schedule => 'manual' },
        ] }, 'Issue618RestartConfig' ),
    }, 'Developer::Dashboard::RuntimeManager';
    my @internal = $rt->_collector_stop_targets( {}, 1 );
    my @plain = $rt->_collector_stop_targets( {}, 0 );
    is_deeply( [ map { $_->{name} } @internal ], [ 'alpha618', 'manual618' ],
        'internal restart keeps configured idle collectors in its detailed stop results' );
    is( scalar @plain, 0,
        'ordinary internal stop can still restrict targets to loop evidence' );
}
{
    no warnings qw(redefine once);
    my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
    my @started;
    $rt->{config} = bless { collectors => [
        { name => 'alpha618', interval => 30 },
        { name => 'manual618', schedule => 'manual' },
    ] }, 'Issue618RestartConfig';
    local *Developer::Dashboard::RuntimeManager::stop_all = sub {
        return {
            web_pid => undef,
            collector_results => [
                { name => 'alpha618', status => 'stopped' },
                { name => 'manual618', status => 'stopped' },
            ],
        };
    };
    local *Developer::Dashboard::RuntimeManager::start_collectors = sub {
        my ( $self, %args ) = @_;
        @started = @{ $args{names} || [] };
        return map { { name => $_, pid => 618907 } } @started;
    };
    local *Developer::Dashboard::RuntimeManager::_restart_web_with_retry = sub { 618908 };
    $rt->restart_all;
    is_deeply( \@started, ['alpha618'],
        'restart selects an idle automatic collector and leaves an idle manual collector on-demand' );
}
{
    no warnings qw(redefine once);
    my $dir = tempdir( CLEANUP => 1 );
    my $pidfile = File::Spec->catfile( $dir, 'alpha618.pid' );
    my $state_dir = File::Spec->catdir( $dir, 'alpha618' );
    mkdir $state_dir or die "$state_dir: $!";
    my $statefile = File::Spec->catfile( $state_dir, 'loop.json' );
    open my $fh, '>', $pidfile or die "$pidfile: $!";
    print {$fh} "618905\n" or die "$pidfile: $!";
    close $fh or die "$pidfile: $!";
    open $fh, '>', $statefile or die "$statefile: $!";
    print {$fh} "{}\n" or die "$statefile: $!";
    close $fh or die "$statefile: $!";
    my $cr = bless {}, 'Developer::Dashboard::CollectorRunner';
    local *Developer::Dashboard::CollectorRunner::_with_loop_publication_lock = sub {
        my ( $self, $name, $callback ) = @_;
        return $callback->();
    };
    local *Developer::Dashboard::CollectorRunner::_statefile = sub { $statefile };
    local *Developer::Dashboard::CollectorRunner::_pidfile = sub { $pidfile };
    local *Developer::Dashboard::CollectorRunner::loop_state = sub {
        return {
            name => 'alpha618', pid => 618905, runtime => 'root618', home => '/root618',
            kind => 'collector', startticks => '123456', active_worker_pids => [],
        };
    };
    local *Developer::Dashboard::CollectorRunner::_unlink_path = sub {
        my ( $self, $file ) = @_;
        return 0 if $file eq $statefile;
        return unlink $file;
    };
    my $warning = '';
    local $SIG{__WARN__} = sub { $warning .= join '', @_ };
    my $clean = $cr->_cleanup_loop_files(
        'alpha618', {
            name => 'alpha618', pid => 618905, runtime => 'root618', home => '/root618',
            kind => 'collector', startticks => '123456',
        }, 1 );
    ok( !$clean && -f $pidfile && -f $statefile
          && $warning =~ /Unable to remove collector state file/,
        'failed state-record removal leaves both collector loop files intact' );
}
{
    no warnings qw(redefine once);
    local $Issue618CleanupLock::ACTIVE = 0;
    local $Issue618CleanupLock::MARKED_UNDER_LOCK = 0;
    local $Issue618CleanupLock::RECORDED_UNDER_LOCK = 0;
    local $Issue618CleanupLock::CLEARED_UNDER_LOCK = 0;
    my $cr = bless {
        collectors => bless {}, 'Issue618CleanupLock',
    }, 'Developer::Dashboard::CollectorRunner';
    local *Developer::Dashboard::CollectorRunner::_with_loop_publication_lock = sub {
        my ( $self, $name, $callback ) = @_;
        local $Issue618CleanupLock::ACTIVE = 1;
        return $callback->();
    };
    local *Developer::Dashboard::CollectorRunner::_statefile = sub { '/missing/alpha618.loop' };
    local *Developer::Dashboard::CollectorRunner::_pidfile = sub { '/missing/alpha618.pid' };
    my $clean = $cr->_cleanup_loop_files(
        'alpha618', { state_absent => 1 }, 1, 1, 1 );
    ok( $clean && $Issue618CleanupLock::RECORDED_UNDER_LOCK,
        'user stop status is recorded while the loop publication lock remains held' );
}
{
    no warnings qw(redefine once);
    local $Issue618CleanupLock::ACTIVE = 0;
    local $Issue618CleanupLock::RECORDED_UNDER_LOCK = 0;
    my $cr = bless {
        collectors => bless {}, 'Issue618CleanupLock',
    }, 'Developer::Dashboard::CollectorRunner';
    local *Developer::Dashboard::CollectorRunner::_with_loop_publication_lock = sub {
        my ( $self, $name, $callback ) = @_;
        local $Issue618CleanupLock::ACTIVE = 1;
        return $callback->();
    };
    local *Developer::Dashboard::CollectorRunner::_statefile = sub { '/missing/alpha618.loop' };
    local *Developer::Dashboard::CollectorRunner::_pidfile = sub { '/missing/alpha618.pid' };
    my $clean = $cr->_cleanup_loop_files(
        'alpha618', {
            name => 'alpha618', pid => 618912, runtime => 'root618', home => '/root618',
            kind => 'collector', startticks => '123456',
        }, 1, 1, 1 );
    ok( $clean && $Issue618CleanupLock::RECORDED_UNDER_LOCK,
        'graceful loop shutdown reconciles user-stop status after both files disappear' );
}
{
    no warnings qw(redefine once);
    local $Issue618CleanupLock::ACTIVE = 0;
    local $Issue618CleanupLock::CLEARED_UNDER_LOCK = 0;
    my $cr = bless {
        collectors => bless {}, 'Issue618CleanupLock',
    }, 'Developer::Dashboard::CollectorRunner';
    local *Developer::Dashboard::CollectorRunner::_with_loop_publication_lock = sub {
        my ( $self, $name, $callback ) = @_;
        local $Issue618CleanupLock::ACTIVE = 1;
        return $callback->();
    };
    local *Developer::Dashboard::CollectorRunner::_statefile = sub { '/missing/alpha618.loop' };
    local *Developer::Dashboard::CollectorRunner::_pidfile = sub { '/missing/alpha618.pid' };
    my $clean = $cr->_cleanup_loop_files(
        'alpha618', { state_absent => 1 }, 1, 1, 0 );
    ok( $clean && $Issue618CleanupLock::CLEARED_UNDER_LOCK,
        'internal stop clears stale running state under the publication lock without a user-stop timestamp' );
}
{
    no warnings qw(redefine once);
    my $dir = tempdir( CLEANUP => 1 );
    my $pidfile = File::Spec->catfile( $dir, 'alpha618.pid' );
    my $state_dir = File::Spec->catdir( $dir, 'alpha618' );
    mkdir $state_dir or die "$state_dir: $!";
    my $statefile = File::Spec->catfile( $state_dir, 'loop.json' );
    _write( $pidfile, "618911\n" );
    _write( $statefile, "{}\n" );
    my $cr = bless {
        collectors => bless {}, 'Issue618StatusFailureStore',
    }, 'Developer::Dashboard::CollectorRunner';
    local *Developer::Dashboard::CollectorRunner::_with_loop_publication_lock = sub {
        my ( $self, $name, $callback ) = @_;
        return $callback->();
    };
    local *Developer::Dashboard::CollectorRunner::_statefile = sub { $statefile };
    local *Developer::Dashboard::CollectorRunner::_pidfile = sub { $pidfile };
    local *Developer::Dashboard::CollectorRunner::loop_state = sub {
        return {
            name => 'alpha618', pid => 618911, runtime => 'root618', home => '/root618',
            kind => 'collector', startticks => '123456', active_worker_pids => [],
        };
    };
    my $warning = '';
    local $SIG{__WARN__} = sub { $warning .= join '', @_ };
    my $clean = eval {
        $cr->_cleanup_loop_files(
            'alpha618', {
                name => 'alpha618', pid => 618911, runtime => 'root618', home => '/root618',
                kind => 'collector', startticks => '123456',
            }, 1, 1, 1 );
    };
    ok( !$clean && -f $pidfile && -f $statefile
          && !$@ && $warning =~ /Unable to record collector 'alpha618' stopped status/,
        'status write failure is unconfirmed and leaves both loop files intact' );
}
{
    no warnings qw(redefine once);
    my $dir = tempdir( CLEANUP => 1 );
    my $paths = bless { dir => $dir }, 'Issue618CollectorLockPaths';
    my $store = bless { paths => $paths }, 'Developer::Dashboard::Collector';
    my $status = File::Spec->catfile( $dir, 'status.json' );
    $store->_atomic_write_json( $status, {
        name => 'alpha618', running => 1, active_runs => 3,
        stopped_at => 'previous user stop',
    } );
    my $written = $store->clear_running('alpha618');
    my $after = $store->_read_status_file($status);
    ok( $written && !$after->{running} && !$after->{active_runs}
          && $after->{stopped_at} eq 'previous user stop',
        'internal stopped-state cleanup clears stale running fields without recording a user stop' );
}
{
    no warnings qw(redefine once);
    require Fcntl;
    my $dir = tempdir( CLEANUP => 1 );
    my $paths = bless { dir => $dir }, 'Issue618CollectorLockPaths';
    my $store = bless { paths => $paths }, 'Developer::Dashboard::Collector';
    my $lock = File::Spec->catfile( $dir, '.status.lock' );
    my $ready = "$lock.ready";
    my $locker_err = gensym();
    my $locker = open3(
        my $locker_in, my $locker_out, $locker_err,
        $^X, $helper, 'hold-lock', $lock, $ready
    );
    close $locker_in;
    my $ready_until = time() + 2;
    sleep 0.01 while !-f $ready && time() < $ready_until;
    if ( !-f $ready ) {
        kill 'KILL', $locker;
        my $locker_stdout = do { local $/; <$locker_out> } // '';
        my $locker_stderr = do { local $/; <$locker_err> } // '';
        waitpid( $locker, 0 );
        die "status lock holder did not acquire lock: $locker_stdout$locker_stderr";
    }
    local $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE = time() + 0.04;
    my $before = time();
    my $error = eval { $store->record_stopped('alpha618'); '' } || $@;
    my $elapsed = time() - $before;
    my $locker_stdout = do { local $/; <$locker_out> } // '';
    my $locker_stderr = do { local $/; <$locker_err> } // '';
    waitpid( $locker, 0 );
    is( $?, 0, 'status lock holder exits successfully' )
        or diag "status lock holder output: $locker_stdout$locker_stderr";
    like( $error, qr/Collector status lock was not acquired before the shared deadline/,
        'stop status update reports an unavailable status lock at the deadline' );
    ok( $elapsed < 0.25,
        'stop status lock contention cannot outlive the shared deadline' );
}
{
    no warnings qw(redefine once);
    require Fcntl;
    my $dir = tempdir( CLEANUP => 1 );
    my $paths = bless { dir => $dir }, 'Issue618CollectorLockPaths';
    my $store = bless { paths => $paths }, 'Developer::Dashboard::Collector';
    my $lock = File::Spec->catfile( $dir, '.log.lock' );
    my $ready = "$lock.ready";
    my $locker_err = gensym();
    my $locker = open3(
        my $locker_in, my $locker_out, $locker_err,
        $^X, $helper, 'hold-lock', $lock, $ready
    );
    close $locker_in;
    my $ready_until = time() + 2;
    sleep 0.01 while !-f $ready && time() < $ready_until;
    if ( !-f $ready ) {
        kill 'KILL', $locker;
        my $locker_stdout = do { local $/; <$locker_out> } // '';
        my $locker_stderr = do { local $/; <$locker_err> } // '';
        waitpid( $locker, 0 );
        die "log lock holder did not acquire lock: $locker_stdout$locker_stderr";
    }
    local $Developer::Dashboard::ProcessSupervision::STOP_DEADLINE = time() + 0.04;
    my $before = time();
    my $error = eval {
        $store->append_log_entry( 'alpha618', source => 'stop test', error => 'pinned' );
        '';
    } || $@;
    my $elapsed = time() - $before;
    my $locker_stdout = do { local $/; <$locker_out> } // '';
    my $locker_stderr = do { local $/; <$locker_err> } // '';
    waitpid( $locker, 0 );
    is( $?, 0, 'log lock holder exits successfully' )
        or diag "log lock holder output: $locker_stdout$locker_stderr";
    like( $error, qr/Collector log lock was not acquired before the shared deadline/,
        'stop log update reports an unavailable log lock at the deadline' );
    ok( $elapsed < 0.25,
        'stop log lock contention cannot outlive the shared deadline' );
}
{
    no warnings qw(redefine once);
    my $cr = bless {}, 'Developer::Dashboard::CollectorRunner';
    my @cleanup_args;
    local *Developer::Dashboard::CollectorRunner::_pidfile = sub { '/missing/alpha618.pid' };
    local *Developer::Dashboard::CollectorRunner::_statefile = sub { '/missing/alpha618.loop' };
    local *Developer::Dashboard::CollectorRunner::_find_running_loop = sub { undef };
    local *Developer::Dashboard::CollectorRunner::_state_active_worker_pids = sub { () };
    local *Developer::Dashboard::CollectorRunner::_cleanup_loop_files = sub {
        my ( $self, @args ) = @_;
        @cleanup_args = @args;
        return 1;
    };
    my $stopped = $cr->stop_loop( 'alpha618', { record_user_stop => 0 } );
    ok( !defined $stopped && $cleanup_args[3] && !$cleanup_args[4],
        'internal restart reconciles idle status without recording a user stop' );
}
{
    no warnings qw(redefine once);
    my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
    my @started;
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
        return (
            { name => 'alpha618', pid => undef, status => 'stopped' },
            { name => 'collector-supervisor', pid => 618909, status => 'left standing' },
        );
    };
    local *Developer::Dashboard::RuntimeManager::start_named_collector = sub {
        push @started, $_[1]{name};
        return { name => $_[1]{name}, pid => 618910 };
    };
    my $result = $rt->restart_target( scope => 'collector' );
    my ($alpha) = grep { ($_->{name} || '') eq 'alpha618' } @{ $result->{collectors} || [] };
    ok( !@started && $alpha && $alpha->{status} eq 'not restarted',
        'unnamed collector restart does not report a withheld collector as successfully restarted' );
}
{
    no warnings qw(redefine once);
    require Developer::Dashboard::UpdateManager;
    my @stop_options;
    my $runner = bless { stop_options => \@stop_options }, 'Issue618StopOptionsRunner';
    my $store = bless {}, 'Issue618StopOptionsStore';
    my $rt = bless { runner => $runner, collectors => $store }, 'Developer::Dashboard::RuntimeManager';
    my $updater = bless { runner => $runner }, 'Developer::Dashboard::UpdateManager';
    $rt->_stop_loop_failures('rollback618');
    $updater->_stop_collectors('update618');
    local *Developer::Dashboard::RuntimeManager::_collector_job_by_name = sub { return { name => 'watch618' } };
    local *Developer::Dashboard::RuntimeManager::_collector_stalled_for_watchdog = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_collector_watchdog_window = sub { ( 0, 'window618', 0 ) };
    local *Developer::Dashboard::RuntimeManager::_collector_restart_limit = sub { 5 };
    local *Developer::Dashboard::RuntimeManager::_loop_job_for_named_start = sub { return { name => 'watch618' } };
    local *Developer::Dashboard::RuntimeManager::_collector_runtime_ready = sub { 1 };
    local *Developer::Dashboard::RuntimeManager::_log_collector_watchdog_event = sub { 1 };
    $rt->_supervise_one_collector( 'watch618', { pid => 618913 } );
    is_deeply( [ map { $_->{record_user_stop} } @stop_options ], [ 0, 0, 0 ],
        'rollback, update, and watchdog stops never create user-stop records implicitly' );
}
{
    no warnings qw(redefine once);
    my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
    my $starts = 0;
    local *Developer::Dashboard::RuntimeManager::stop_collectors = sub {
        return (
            { name => 'alpha618', status => 'stopped' },
            { name => 'collector-supervisor', pid => 618906, status => 'left standing', details => 'supervisor survived' },
        );
    };
    local *Developer::Dashboard::RuntimeManager::start_named_collector = sub { $starts++; return () };
    my $result = $rt->restart_target( scope => 'collector', name => 'alpha618' );
    my ($alpha) = grep { ($_->{name} || '') eq 'alpha618' } @{ $result->{collectors} || [] };
    ok( !$starts && $alpha && $alpha->{status} eq 'not restarted',
        'named restart reports the requested collector withheld by a surviving supervisor' );
}
{
    no warnings qw(redefine once);
    my $rt = bless {}, 'Developer::Dashboard::RuntimeManager';
    local *Developer::Dashboard::RuntimeManager::_stop_collector_supervisor = sub {
        return { pid => 618902, status => 'left standing', details => 'supervisor survived' };
    };
    my $result = $rt->_set_collector_supervisor_targets([]);
    ok( ref($result) eq 'HASH' && $result->{status} eq 'left standing',
        'empty supervisor targets preserve a surviving supervisor verdict' );
}

{
    package Issue618CleanupLock;
    our ( $ACTIVE, $MARKED_UNDER_LOCK, $RECORDED_UNDER_LOCK, $CLEARED_UNDER_LOCK );
    sub mark_stopped {
        $MARKED_UNDER_LOCK = $ACTIVE ? 1 : 0;
        return 1;
    }
    sub record_stopped {
        $RECORDED_UNDER_LOCK = $ACTIVE ? 1 : 0;
        return 1;
    }
    sub clear_running {
        $CLEARED_UNDER_LOCK = $ACTIVE ? 1 : 0;
        return 1;
    }
}
{
    package Issue618StatusFailureStore;
    sub record_stopped { die "status lock timeout\n" }
}
{
    package Issue618StopOptionsRunner;
    sub stop_loop {
        my ( $self, $name, $options ) = @_;
        push @{ $self->{stop_options} }, $options;
        return undef;
    }
    sub start_loop { return 618914 }
}
{
    package Issue618StopOptionsStore;
    sub read_status { return {} }
    sub write_status { return 1 }
}
{
    package Issue618CollectorLockPaths;
    sub collector_dir { return $_[0]->{dir} }
    sub secure_file_permissions { return 1 }
    sub atomic_write_secure {
        my ( $self, $pending, $target, $text ) = @_;
        open my $fh, '>:raw', $pending or die "$pending: $!";
        print {$fh} $text or die "$pending: $!";
        close $fh or die "$pending: $!";
        rename $pending, $target or die "$target: $!";
        return $target;
    }
}

{
    no warnings qw(redefine once);
    require Developer::Dashboard::PageRuntime;
    my $records = File::Spec->catdir( $tmp, 'ajax-sweep-latch-618' );
    mkdir $records or die "$records: $!";
    my $latched = File::Spec->catfile( $records, '99999999.record' );
    open my $fh, '>', $latched or die "$latched: $!";
    print {$fh} "pid=99999999\npgid=99999999\nstarttime=1\ncensus_unjudged=1\n"
      or die "$latched: $!";
    close $fh or die "$latched: $!";
    local *Developer::Dashboard::PageRuntime::_saved_ajax_start_token = sub { undef };
    local *Developer::Dashboard::PageRuntime::_saved_ajax_start_ticks = sub { undef };
    my $pages = bless {}, 'Developer::Dashboard::PageRuntime';
    $pages->_sweep_saved_ajax_spawn_records($records);
    ok( -f $latched,
        'saved-Ajax spawn sweep retains a dead record with census_unjudged latch' );

    my $clear = File::Spec->catfile( $records, '99999998.record' );
    open my $cfh, '>', $clear or die "$clear: $!";
    print {$cfh} "pid=99999998\npgid=99999998\nstarttime=1\n"
      or die "$clear: $!";
    close $cfh or die "$clear: $!";
    $pages->_sweep_saved_ajax_spawn_records($records);
    ok( !-f $clear,
        'saved-Ajax spawn sweep removes an unlatched record proved clear' );
}

{
    no warnings qw(redefine once);
    {
        package Issue618DeadPairStore;
        sub ajax_spawn_records_dir { return $_[0]->{dir} }
    }
    my $records = File::Spec->catdir( $tmp, 'ajax-dead-pair-618' );
    mkdir $records or die "$records: $!";
    my $record = File::Spec->catfile( $records, '99999997.record' );
    open my $fh, '>', $record or die "$record: $!";
    print {$fh} "pid=99999997\npgid=99999997\nstarttime=1\npair=99999996:1\n"
      or die "$record: $!";
    close $fh or die "$record: $!";
    my $rt = bless { files => bless( { dir => $records }, 'Issue618DeadPairStore' ) },
      'Developer::Dashboard::RuntimeManager';
    local *Developer::Dashboard::RuntimeManager::_proc_tree_rows = sub { undef };
    local *Developer::Dashboard::RuntimeManager::_pid_is_running = sub { 0 };
    local *Developer::Dashboard::RuntimeManager::_positively_foreign_pid = sub { 0 };
    my $clean = $rt->_terminate_recorded_ajax_trees;
    ok( $clean,
        'no-listing cash-out judges every retained pair dead before cleanup' );
    ok( !-f $record,
        'no-listing cash-out consumes a record after all retained pids are confirmed dead' );
}

done_testing();

__END__

=head1 NAME

t/1203-issue618-stop-bounds.t - hung stop commands and scans bounded

=head1 PURPOSE

Pins issue 618: every external stop command and process-table
scan is wall-clock bounded and charged to one shared deadline,
a failed KILL is reported truthfully instead of dying, record
consumption rechecks the published generation under lock, and
the identity gate is never skipped to save time. It also pins
collector status and log lock deadlines, graceful loop cleanup,
and separate internal versus user-stop status updates.

=head1 WHY IT EXISTS

At the 479 head a hung taskkill or table read sits outside every
bound, a failed KILL dies, and scans are uncharged to the stop
budget, so no shared ceiling is assured.

=head1 TEST REVIEW PINS

The final test block also pins the issue 618 review findings: an
empty process census is unknown, empty PowerShell listener output
is distinct from a failed query, restart selection excludes manual
collectors, and per-pid ps accepts the silent missing-pid exit as
an absent process. Record consumption reloads under its stable
sibling lock, takes fresh process evidence for newly merged pairs,
persists retained pairs, and refuses same-process signal re-entry
while that lock is active. Process-title and creation-time reads
accept a confirmed missing pid without accepting silent failures for
live pids. Web-state and collector publication locks stop waiting at
the shared deadline, and an unconfirmed cleanup stays unclean. Restart keeps
configured automatic idle collectors in selection, reports collectors
withheld by a surviving supervisor, and does not record idle internal stops
as user stops. The Windows output-redirection fixture uses a child created
by the test and always reaps it. The saved-Ajax spawn sweep keeps a
census-unjudged record and still removes an unlatched record it proves clear.
When the process listing is unavailable, cash-out can consume a record with
retained pairs only after the worker, every pair, and both groups are proved
gone under the record lock.

=head1 WHEN TO USE

Before releasing 618 implementation, at its hostile read, and
on any change to the signal leaves or process-table readers.

=head1 HOW TO USE

    prove -b -l -j 10 t/1203-issue618-stop-bounds.t

=head1 WHAT USES IT

The 618 pair, the cross-pair pin attacker, and proof legs.
On MSWin32 the product's own resolvers, CIM listings (full
and one-pid), real-listing generation refusal and
_send_signal KILL of this test's own sleeper run for real,
nothing stubbed and no script copied. That is the whole of
the real Windows claim: exact gated argv and the identity
roads are fake-staged on POSIX and skip by name on Windows,
where a batch fake cannot discriminate the script, and the
taskkill not-found leaf is never staged real, since sending
to a reaped pid could land on whoever the number was
reissued to. POSIX ps and process-group fixtures run on Unix;
the Windows-specific CIM, taskkill, failed-KILL and shutdown
cells remain active on Windows. A skip is not a pass for those
Windows cells.

The stalled taskkill-helper pin runs only on native Windows. It
returns a real sleeping helper child and verifies termination,
reaping, that the original command root stays unreaped until the
helper finishes, native fallback for the original command, and
bounded completion. Non-Windows legs skip it because they cannot
judge Windows child termination. Fixture cleanup reaps owned
children before signalling and checks a captured start token for
reparented child pids; logged pids without captured identity are
only observed, never signalled.

=head1 EXAMPLES

A fake taskkill hanging 20 seconds under a 4 second deadline
must answer truthful failure inside the shared deadline,
including its reserved child termination and reap window. The
child driver makes a product hang red a cell, never a leg.

On Windows, a deliberately stalled helper must be killed and
reaped, the original child must be ended by the native fallback,
and the command must return inside the shared deadline.

An empty process census for a live recorded worker must latch
uncertainty, and a concurrent latch published before cash-out
must survive the final locked check. A retained pair discovered
by another cash-out must be judged against fresh process evidence
before the record is consumed. When the listing is unavailable, a
dead worker with dead retained pairs can still be consumed under
the record lock. The next saved-Ajax spawn keeps a persisted
census-unjudged latch during its record sweep. A stopped manual
collector must not be selected for automatic restart. Native
workflow runs also select both focused suites for ordinary branch
names, so path-triggered changes cannot build without running tests.

=cut
