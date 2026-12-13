use strict;
use warnings;

# Issue 343 pins, child-process modes. This file re-executes
# itself as its own drivers, the t/1103 shape: a websocket
# driver that holds a subscription against the real serve, an
# HTTP driver that holds an Ajax request open, and a plain
# sleeper for decoys. The modes run before Test::More is
# loaded and exit before the pin body begins.
$SIG{PIPE} = 'IGNORE';

sub _env { my ($k) = @_; return defined $ENV{$k} ? $ENV{$k} : q{} }

if ( _env('DD1123_CHILD') eq 'wsdrive' ) {
    require FindBin;
    require File::Spec;
    my $tlib = File::Spec->catdir( $FindBin::Bin, 'lib' );
    require lib;
    lib->import($tlib);
    require Local::WebSocketProbe;
    require Developer::Dashboard::FileRegistry;
    my $home     = _env('DD1123_HOME');
    my $port     = _env('DD1123_PORT');
    my $identity = _env('DD1123_IDENTITY');
    my $census   = _env('DD1123_CENSUS');
    my $user     = _env('DD1123_USER') || 'ws-helper';
    my $hold     = _env('DD1123_HOLD') || 600;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    eval { $auth->add_user( username => $user, password => 'ws-helper-password' ) };
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => $user, remote_addr => '127.0.0.1' );
    my $cookie   = 'dashboard_session=' . $session->{session_id};
    # The companion binds its port after the serve's web
    # port answers, and under load the gap runs to minutes;
    # the handshake is retried inside the driver until the
    # companion accepts, so a section's staging never races
    # the companion's start.
    my ( $sock, $status );
    my $hs_deadline = time() + ( $hold > 300 ? 280 : $hold - 10 );
    while (1) {
        ( $sock, $status ) = Local::WebSocketProbe::ws_handshake( $port, cookie => $cookie );
        last if $sock && $status =~ /101/;
        if ( time() >= $hs_deadline ) {
            print STDERR "wsdrive: handshake failed: " . ( defined $status ? $status : 'no socket' ) . "\n";
            exit 2;
        }
        sleep 2;
    }
    Local::WebSocketProbe::ws_send_text( $sock, $identity );
    open my $cf, '>', $census or exit 3;
    $cf->autoflush(1);
    my %seen;
    my $frames   = 0;
    my $deadline = time() + $hold;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        if ( !defined $opcode ) {
            # A read timeout and a closed socket both come
            # back from the probe as an empty result, and
            # only the close ends the hold: treating a
            # one-second scheduling pause as the close
            # would detach a live subscription and turn its
            # producer into a no-listener one before the
            # form under judgement ever runs. A one-byte
            # peek tells them apart - it returns 0 at end
            # of file and would-block on a live socket.
            my $peek = q{};
            my $n = recv( $sock, $peek, 1, 2 );
            last if defined $n && $n == 0;
            next;
        }
        next if $opcode != 1 || !defined $payload;
        $frames++;
        if ( $frames == 1 ) {
            my $s = substr( $payload, 0, 90 );
            $s =~ s/\n/ /g;
            print {$cf} "frame1: $s\n";
        }
        if ( $payload =~ /Subscription refused/ && !$seen{refused}++ ) {
            my $s = substr( $payload, 0, 90 );
            $s =~ s/\n/ /g;
            print {$cf} "refused: $s\n";
        }
        if ( $payload =~ /"identity"\s*:\s*"([^"]+)"/ && $1 ne $identity ) { next; }
        if ( $payload =~ /tree tick parent=(\d+) child=(\d+)/ && !$seen{$1}++ ) {
            print {$cf} "family $1 $2\n";
        }
        if ( $payload =~ /short tick parent=(\d+)/ && !$seen{$1}++ ) {
            print {$cf} "family $1 $1\n";
        }
    }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'httpdrive' ) {
    require IO::Socket::INET;
    my $url = _env('DD1123_URL');
    my $out = _env('DD1123_OUT');
    my ( $host, $port, $path ) = $url =~ m{^http://([^:/]+):(\d+)(/.*)$};
    exit 2 if !$host;
    my $sock = IO::Socket::INET->new( PeerHost => $host, PeerPort => $port, Proto => 'tcp', Timeout => 30 );
    exit 3 if !$sock;
    $sock->autoflush(1);
    print {$sock} "GET $path HTTP/1.1\r\nHost: $host:$port\r\nConnection: close\r\n\r\n";
    open my $of, '>', $out or exit 4;
    $of->autoflush(1);
    my $buf;
    while (1) {
        my $n = sysread( $sock, $buf, 4096 );
        last if !defined $n || $n == 0;
        print {$of} $buf;
    }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'fakemaster' ) {
    my $fm_port = _env('DD1123_PORT') or exit 2;
    $0 = "d2 web: 127.0.0.1:$fm_port";
    require IO::Socket::INET;
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => $fm_port, Proto => 'tcp',
        Listen => 5, ReuseAddr => 0 );
    exit 3 if !$listener;
    my $count_file = _env('DD1123_COUNT') or exit 2;
    $SIG{TERM} = sub {
        if ( open my $cf, '>>', $count_file ) { print {$cf} "TERM\n"; close $cf; }
    };
    if ( open my $rf, '>', _env('DD1123_READY') ) { print {$rf} "ready\n"; close $rf; }
    while (1) { sleep 5; }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'sleeper' ) {
    $0 = _env('DD1123_TITLE') if _env('DD1123_TITLE');
    my $hold = _env('DD1123_HOLD') || 600;
    my $end  = time() + $hold;
    while ( time() < $end ) { select undef, undef, undef, 0.5; }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'ajaxstaged' ) {
    # The token-source staging driver: builds the web
    # app on its fixture home in this process with every
    # procfs root the token path may consult pointed at
    # an empty directory, then serves one saved-Ajax
    # request in-process. The request's worker is
    # spawned from this process and its spawn record is
    # written from this process, under the staged root;
    # the driver then stands until the parent kills it,
    # leaving the recorded tree standing for the
    # cash-out half of the cell.
    my $home  = _env('DD1123_HOME');
    my $root  = _env('DD1123_PROCFS_ROOT');
    my $apath = _env('DD1123_AJAX');
    $ENV{HOME} = $home;
    if ( my $tz = _env('DD1123_TZ') ) {
        # The zone-shifted token staging: this process,
        # and the ps it consults for the token, run under
        # the shifted zone from before the app is built.
        $ENV{TZ} = $tz;
        require POSIX;
        POSIX::tzset();
    }
    require Developer::Dashboard::CollectorRunner;
    require Developer::Dashboard::RuntimeManager;
    require Developer::Dashboard::ActionRunner;
    require Developer::Dashboard::ProcessSupervision;
    $Developer::Dashboard::CollectorRunner::PROCFS_ROOT   = $root;
    $Developer::Dashboard::RuntimeManager::PROCFS_ROOT     = $root;
    $Developer::Dashboard::ActionRunner::PROCFS_ROOT       = $root;
    $Developer::Dashboard::ProcessSupervision::PROCFS_ROOT = $root;
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::PageStore;
    require Developer::Dashboard::Config;
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    require Developer::Dashboard::Web::App;
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $store = Developer::Dashboard::PageStore->new( paths => $paths );
    my $config =
      Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $auth =
      Developer::Dashboard::Auth->new( files => $files, paths => $paths );
    eval { $auth->add_user( username => 'ajax-helper', password => 'ajax-helper-password' ) };
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ajax-helper', remote_addr => '127.0.0.1' );
    my $cookie   = 'dashboard_session=' . $session->{session_id};
    my $app      = Developer::Dashboard::Web::App->new(
        auth     => $auth,
        config   => $config,
        pages    => $store,
        sessions => $sessions,
    );
    my $r = $app->handle(
        path        => "/ajax/$apath",
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1', cookie => $cookie },
    );
    if ( ref $r eq 'ARRAY' && ref $r->[2] eq 'HASH' && ref $r->[2]{stream} eq 'CODE' ) {
        $r->[2]{stream}->( sub { } );
    }
    my $end = time() + 600;
    while ( time() < $end ) { select undef, undef, undef, 0.5; }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'ajaxthrow' ) {
    # The token-lookup-throw staging driver. A throwing
    # lookup cannot be staged inside a whole request:
    # the spawn's open3 peaks at seven free descriptors
    # and holds two, while the fallback's capture throws
    # only at three free or fewer, so no single limit
    # lets the spawn succeed and the lookup fail; and
    # the temporary-directory route is closed because
    # the temp-file machinery validates its directory
    # and falls back to a sound one. The throw is
    # therefore staged at the seam the finding names -
    # the record call in the serving process, the
    # failed-listing cell's in-process precedent - with
    # the descriptor limit set for the lookup alone,
    # and a whole request served beside it as the
    # guard that this driver streams and ends its
    # worker normally. The driver builds the web app on
    # its fixture home with the procfs roots pointed at
    # an empty directory, so the token lookup takes the
    # ps fallback; serves one saved-Ajax request; then
    # spawns a standing worker of its own, lowers its
    # descriptor limit to two above its open count, and
    # calls the record seam on that worker, recording
    # whether the call returned or threw.
    my $home  = _env('DD1123_HOME');
    my $root  = _env('DD1123_PROCFS_ROOT');
    my $apath = _env('DD1123_AJAX');
    my $out   = _env('DD1123_OUT');
    $ENV{HOME} = $home;
    require File::Spec;
    require Developer::Dashboard::CollectorRunner;
    require Developer::Dashboard::RuntimeManager;
    require Developer::Dashboard::ActionRunner;
    require Developer::Dashboard::ProcessSupervision;
    $Developer::Dashboard::CollectorRunner::PROCFS_ROOT   = $root;
    $Developer::Dashboard::RuntimeManager::PROCFS_ROOT     = $root;
    $Developer::Dashboard::ActionRunner::PROCFS_ROOT       = $root;
    $Developer::Dashboard::ProcessSupervision::PROCFS_ROOT = $root;
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::PageStore;
    require Developer::Dashboard::Config;
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    require Developer::Dashboard::Web::App;
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $store = Developer::Dashboard::PageStore->new( paths => $paths );
    my $config =
      Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $auth =
      Developer::Dashboard::Auth->new( files => $files, paths => $paths );
    eval { $auth->add_user( username => 'ajax-helper', password => 'ajax-helper-password' ) };
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ajax-helper', remote_addr => '127.0.0.1' );
    my $cookie   = 'dashboard_session=' . $session->{session_id};
    my $app      = Developer::Dashboard::Web::App->new(
        auth     => $auth,
        config   => $config,
        pages    => $store,
        sessions => $sessions,
    );
    my $body = '';
    my $status = 0;
    my $error = eval {
        my $r = $app->handle(
            path        => "/ajax/$apath",
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1', cookie => $cookie },
        );
        $status = ( ref $r eq 'ARRAY' && $r->[0] ) ? $r->[0] : 0;
        if ( ref $r eq 'ARRAY' && ref $r->[2] eq 'HASH' && ref $r->[2]{stream} eq 'CODE' ) {
            $r->[2]{stream}->( sub { $body .= $_[0] if defined $_[0]; } );
        }
        elsif ( ref $r eq 'ARRAY' && ref $r->[2] eq 'ARRAY' ) {
            $body .= $_ for grep { defined } @{ $r->[2] };
        }
        1;
    } ? '' : ( $@ || 'unknown error' );
    chomp $error;
    my ($worker) = $apath =~ /^(.*)\.pl\z/;
    my $census = File::Spec->catfile( $home, 'census', "$worker.txt" );
    my $wpid;
    if ( open my $cf, '<', $census ) {
        while ( my $line = <$cf> ) { $wpid = $1 if $line =~ /^[A-Z] (\d+)$/; }
        close $cf;
    }
    my $standing = 0;
    if ($wpid) {
        if ( open my $sf, '<', "/proc/$wpid/stat" ) {
            my $stat = do { local $/; <$sf> };
            close $sf;
            if ( defined $stat ) {
                my $rp = rindex( $stat, ')' );
                my @f = $rp >= 0 ? split( ' ', substr( $stat, $rp + 2 ) ) : ();
                $standing = 1 if @f && $f[0] ne 'Z';
            }
        }
    }
    # The seam staging: a standing worker of this
    # driver's own, the descriptor limit lowered to two
    # above the open count so the fallback's capture
    # throws, and the record call made on the worker.
    my $record_died  = 'no';
    my $record_error = '';
    {
        require Developer::Dashboard::GoRoutine;
        my $sw = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, '-e', 'sleep 600;' ], { process_group => 1 } );
        if ($sw) {
            Time::HiRes::sleep(0.5);
            my @fds = glob("/proc/$$/fd/*");
            my $limit = scalar(@fds) + 2;
            syscall( 160, 7, pack( 'Q< Q<', $limit, $limit ) );
            require Developer::Dashboard::PageRuntime;
            my $pr = bless { paths => $paths }, 'Developer::Dashboard::PageRuntime';
            my $ok = eval {
                $pr->_record_saved_ajax_spawn(
                    pid           => $sw,
                    process_group => $sw,
                    singleton     => '',
                );
                1;
            };
            if ( !$ok ) {
                $record_died  = 'yes';
                $record_error = $@ || 'unknown error';
                chomp $record_error;
            }
            kill 'KILL', $sw;
            Developer::Dashboard::GoRoutine::wait_process($sw);
        }
    }
    if ( open my $of, '>', $out ) {
        print {$of} "status=$status\n";
        print {$of} "error=" . ( $error =~ /\S/ ? 'yes' : 'no' ) . "\n";
        print {$of} "error_text=$error\n";
        print {$of} "worker=" . ( $wpid || 'none' ) . "\n";
        print {$of} "worker_standing=" . ( $standing ? 'yes' : 'no' ) . "\n";
        print {$of} "record_died=$record_died\n";
        print {$of} "record_error=$record_error\n";
        print {$of} "body=$body\n";
        close $of;
    }
    my $end = time() + 600;
    while ( time() < $end ) { select undef, undef, undef, 0.5; }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'recyclehelper' ) {
    # The recycled-pid cell's table hand: waits out
    # its delay, then copies the prepared payload's
    # per-pid stat files over the staged process-table
    # root the cash-out is reading, so the table the
    # later passes read is the recycled world.
    my $from  = _env('DD1123_SWAP_FROM');
    my $to    = _env('DD1123_SWAP_TO');
    my $delay = _env('DD1123_DELAY') || 2;
    select undef, undef, undef, $delay;
    if ( opendir my $dh, $from ) {
        for my $entry ( readdir $dh ) {
            next if $entry !~ /^\d+\z/;
            my $sfile = File::Spec->catfile( $from, $entry, 'stat' );
            my $ddir  = File::Spec->catdir( $to, $entry );
            make_path($ddir);
            if ( open my $sf, '<', $sfile ) {
                my $text = do { local $/; <$sf> };
                close $sf;
                if ( open my $df, '>', File::Spec->catfile( $ddir, 'stat' ) ) {
                    print {$df} $text;
                    close $df;
                }
            }
        }
        closedir $dh;
    }
    exit 0;
}

if ( _env('DD1123_CHILD') eq 'watchpair' ) {
    # The wait-loop admission cell's death clock:
    # waits for the start file the parent writes at
    # the cash-out's start, then polls the two given
    # pids and records the elapsed second at which
    # each is first seen dead, so the parent can
    # judge which step of the escalation felled each.
    require Time::HiRes;
    my $wpid_c = _env('DD1123_WATCH_C');
    my $wpid_d = _env('DD1123_WATCH_D');
    my $wout   = _env('DD1123_WATCH_OUT');
    my $wstart = _env('DD1123_WATCH_START');
    my $wguard = time() + 180;
    while ( !-e $wstart && time() < $wguard ) {
        select undef, undef, undef, 0.1;
    }
    my $t0 = 0;
    if ( open my $sf, '<', $wstart ) {
        my $line = <$sf>;
        close $sf;
        $t0 = $line + 0 if defined $line;
    }
    my %seen;
    my $walive = sub {
        my ($pid) = @_;
        open my $fh, '<', "/proc/$pid/stat" or return 0;
        my $s = do { local $/; <$fh> };
        close $fh;
        return 0 if !defined $s;
        my $i = rindex( $s, ')' );
        return 0 if $i < 0;
        my @f = split ' ', substr( $s, $i + 2 );
        return $f[0] ne 'Z' ? 1 : 0;
    };
    my $wend = Time::HiRes::time() + 60;
    while ( Time::HiRes::time() < $wend && keys %seen < 2 ) {
        for my $wpair ( [ C => $wpid_c ], [ D => $wpid_d ] ) {
            next if $seen{ $wpair->[0] } || !$wpair->[1];
            if ( !$walive->( $wpair->[1] ) ) {
                $seen{ $wpair->[0] } = 1;
                if ( open my $of, '>>', $wout ) {
                    printf {$of} "%s %.2f\n", $wpair->[0],
                      Time::HiRes::time() - $t0;
                    close $of;
                }
            }
        }
        select undef, undef, undef, 0.1;
    }
    exit 0;
}

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use Test::More;
use Config ();
plan skip_all => 'the stop and restart census cells are staged on Linux in this file; the other platforms carry their own cells in their own chains'
  if $^O ne 'linux';
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine qw(spawn process_exited wait_process terminate_process);

# Issue 343 pins: on every stop and restart form, everything
# the serve spawned terminates with it, and a restart starts
# clean. The census behind these pins (102 staged cases,
# Faye's staging, accepted on the ticket) found the serve's
# own processes terminating on every form and every spawned
# set surviving every form: an ordinary Ajax call's tree and
# a live subscription's producer tree alike stand outside
# every set the stop path enumerates today.
#
# The ruled shape the pins judge, from the ticket: at the web
# end, the web child's signal handler stops the companion
# first, so the serve loop unwinds through its teardown over
# every live producer before the process writes state and
# exits, on the natural endings as well; a second signal
# during the teardown takes the immediate exit; the control
# side waits for the web pid's exit against a ten-second
# teardown bound before any kill. At the Ajax end, the spawn
# writes a record (pid, process group, start token) the
# control process reads; at stop, each recorded pid is
# start-token-validated before anything is signalled, then
# TERM to the worker's process group, the interval, the
# group KILL, and beside it the validated descendants census
# for the descendants that left the group. The title and
# marker scans stay as finders for unrecorded workers.
#
# Every survival cell is judged by pid and start token, so a
# recycled pid counts as dead. Every form section stages the
# full standing set against one real serve, through the real
# CLI, exactly as the census staged it.

my $REPO = File::Spec->catdir( $Bin, '..' );
$REPO = File::Spec->rel2abs($REPO);
my $PERL = $Config::Config{perlpath} || $^X;

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} $content;
    close $fh;
    return 1;
}

# The fixture Ajax handlers and websocket skills, written
# into a fixture home. Each handler records its tree's pids,
# one line per process, in the home's census directory, in
# the shapes the census staged.
my %AJAX_BODY;
$AJAX_BODY{'tree.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    my $g = fork(); die if !defined $g;',
    '    if ($g == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/tree.txt" or die $!; print {$fh} "C $$\\n"; close $fh; sleep 600; exit 0; }',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/tree.txt" or die $!; print {$fh} "B $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/tree.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "tree standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'leaf.pl'} = join( "\n",
    'open my $fh, \'>>\', "$ENV{HOME}/census/leaf.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "leaf standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'two.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/two.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'open my $fh, \'>>\', "$ENV{HOME}/census/two.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "two standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'deep.pl'} = join( "\n",
    'my $depth = 6;',
    'for my $i (1 .. $depth) {',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/deep.txt" or die $!; print {$fh} "L$i $$\\n"; close $fh;',
    '    last if $i == $depth;',
    '    my $c = fork(); die if !defined $c;',
    '    if ($c) { sleep 600; exit 0; }',
    '}',
    'sleep 600;',
    '' );
$AJAX_BODY{'wide.pl'} = join( "\n",
    'for my $i (1 .. 8) {',
    '    my $c = fork(); die if !defined $c;',
    '    if ($c == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/wide.txt" or die $!; print {$fh} "K$i $$\\n"; close $fh; sleep 600; exit 0; }',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/wide.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "wide standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'stubborn-root.pl'} = join( "\n",
    '$SIG{TERM} = \'IGNORE\';',
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/stubborn-root.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'open my $fh, \'>>\', "$ENV{HOME}/census/stubborn-root.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "stubborn root standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'stubborn-child.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { $SIG{TERM} = \'IGNORE\'; open my $fh, \'>>\', "$ENV{HOME}/census/stubborn-child.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'open my $fh, \'>>\', "$ENV{HOME}/census/stubborn-child.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "stubborn child standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'escapee.pl'} = join( "\n",
    'use POSIX qw(setpgid);',
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    setpgid(0, 0);',
    '    my $g = fork(); die if !defined $g;',
    '    if ($g == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/escapee.txt" or die $!; print {$fh} "C $$\\n"; close $fh; sleep 600; exit 0; }',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/escapee.txt" or die $!; print {$fh} "B $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/escapee.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "escapee standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'daemon.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    my $g = fork(); die if !defined $g;',
    '    if ($g) { exit 0; }',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/daemon.txt" or die $!; print {$fh} "C $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/daemon.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "daemon standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'orphan.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    my $g = fork(); die if !defined $g;',
    '    if ($g == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/orphan.txt" or die $!; print {$fh} "C $$\\n"; close $fh; sleep 600; exit 0; }',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/orphan.txt" or die $!; print {$fh} "B $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'print "orphan root leaving\\n";',
    'exit 0;',
    '' );
$AJAX_BODY{'detached.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/detached.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'print "detached child left, request done\\n";',
    'exit 0;',
    '' );
$AJAX_BODY{'slowterm.pl'} = join( "\n",
    '$SIG{TERM} = sub { sleep 3; exit 0 };',
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { open my $fh, \'>>\', "$ENV{HOME}/census/slowterm.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'open my $fh, \'>>\', "$ENV{HOME}/census/slowterm.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "slowterm standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'escslow.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) { setpgrp(0, 0); $SIG{TERM} = sub { sleep 120; exit 0 }; open my $fh, \'>>\', "$ENV{HOME}/census/escslow.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; }',
    'open my $fh, \'>>\', "$ENV{HOME}/census/escslow.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "escslow standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'escord.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    setpgrp(0, 0);',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/escord.txt" or die $!; print {$fh} "B $$\\n"; close $fh;',
    '    delete $ENV{DEVELOPER_DASHBOARD_AJAX_SINGLETON};',
    '    exec { $^X } $^X, \'-e\', \'sleep 600;\' or exit 1;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/escord.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "escord standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'escnl.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    setpgrp(0, 0);',
    '    my $nm = "esc\\nnl";',
    '    syscall(157, 15, $nm);',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/escnl.txt" or die $!; print {$fh} "B $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/escnl.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "escnl standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'recyc.pl'} = join( "\n",
    'my $c = fork(); die if !defined $c;',
    'if ($c == 0) {',
    '    setpgrp(0, 0);',
    '    $SIG{TERM} = q{IGNORE};',
    '    open my $fh, \'>>\', "$ENV{HOME}/census/recyc.txt" or die $!; print {$fh} "D $$\\n"; close $fh;',
    '    sleep 600; exit 0;',
    '}',
    'open my $fh, \'>>\', "$ENV{HOME}/census/recyc.txt" or die $!; print {$fh} "W $$\\n"; close $fh;',
    'print "recyc standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'leaflet.pl'} = join( "\n",
    'open my $fh, \'>>\', "$ENV{HOME}/census/leaflet.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "leaflet streamed\\n";',
    'sleep 3;',
    'exit 0;',
    '' );
$AJAX_BODY{'spawn-late.pl'} = join( "\n",
    '$SIG{TERM} = sub { my $c = fork(); if (defined $c && $c == 0) { $SIG{TERM} = \'DEFAULT\'; open my $fh, \'>>\', "$ENV{HOME}/census/spawn-late.txt" or die $!; print {$fh} "B $$\\n"; close $fh; sleep 600; exit 0; } };',
    'open my $fh, \'>>\', "$ENV{HOME}/census/spawn-late.txt" or die $!; print {$fh} "A $$\\n"; close $fh;',
    'print "late root standing\\n";',
    'sleep 600;',
    '' );
$AJAX_BODY{'single.pl'} = $AJAX_BODY{'tree.pl'};
$AJAX_BODY{'single.pl'} =~ s/census\/tree\.txt/census\/single.txt/g;

my %WSK_BODY;
my $WSK_TICKS = join( "\n",
    'my $child = fork();',
    'die "fork failed" if !defined $child;',
    'if ($child == 0) { open STDOUT, \'>\', \'/dev/null\' or exit 1; open STDERR, \'>\', \'/dev/null\' or exit 1; while (1) { sleep 1; } exit 0; }',
    'my $n = 0;',
    'while (1) { $n++; print "tree tick parent=$$ child=$child n=$n\\n"; select undef, undef, undef, 0.4; }',
    '' );
$WSK_BODY{wsstub} = join( "\n",
    '$SIG{TERM} = \'IGNORE\';',
    'my $child = fork();',
    'die "fork failed" if !defined $child;',
    'if ($child == 0) { open STDOUT, \'>\', \'/dev/null\' or exit 1; open STDERR, \'>\', \'/dev/null\' or exit 1; while (1) { sleep 1; } exit 0; }',
    'my $n = 0;',
    'while (1) { $n++; print "tree tick parent=$$ child=$child n=$n\\n"; select undef, undef, undef, 0.4; }',
    '' );
$WSK_BODY{wsk1} = $WSK_TICKS;
$WSK_BODY{wsk2} = $WSK_TICKS;
$WSK_BODY{wsk3} = $WSK_TICKS;
$WSK_BODY{wsk4} = $WSK_TICKS;
$WSK_BODY{wsk5} = join( "\n",
    'my $child = fork();',
    'die "fork failed" if !defined $child;',
    'if ($child == 0) {',
    '    my $g = fork();',
    '    if (defined $g && $g == 0) { open STDOUT, \'>\', \'/dev/null\' or exit 1; open STDERR, \'>\', \'/dev/null\' or exit 1; while (1) { sleep 1; } exit 0; }',
    '    open STDOUT, \'>\', \'/dev/null\' or exit 1; open STDERR, \'>\', \'/dev/null\' or exit 1;',
    '    while (1) { sleep 1; }',
    '    exit 0;',
    '}',
    'my $n = 0;',
    'while (1) { $n++; print "tree tick parent=$$ child=$child n=$n\\n"; select undef, undef, undef, 0.4; }',
    '' );

sub _write_fixtures {
    my ($home) = @_;
    my $ajax_dir = File::Spec->catdir( $home, '.developer-dashboard', 'dashboards', 'ajax' );
    make_path($ajax_dir);
    make_path( File::Spec->catdir( $home, 'census' ) );
    make_path( File::Spec->catdir( $home, 'wscratch' ) );
    for my $file ( sort keys %AJAX_BODY ) {
        _write( File::Spec->catfile( $ajax_dir, $file ),
            "use strict;\nuse warnings;\n" . $AJAX_BODY{$file} );
    }
    for my $skill ( sort keys %WSK_BODY ) {
        my $dir = File::Spec->catdir( $home, '.developer-dashboard', 'skills', $skill, 'cli' );
        make_path($dir);
        _write( File::Spec->catfile( $dir, '..', 'SKILL.md' ), "# $skill\n" );
        my $cli = File::Spec->catfile( $dir, 'parent' );
        _write( $cli, "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n" . $WSK_BODY{$skill} );
        chmod 0755, $cli;
    }
    return 1;
}



# ----------------------------------------------------------------
# Parent helpers
# ----------------------------------------------------------------

my @known_pairs;
END {
    for my $p (@known_pairs) {
        eval { kill 'KILL', $p->[0] } if _alive( $p->[0], $p->[1] );
    }
}

# Every process this file spawns or adopts is remembered
# as a pid and start-token pair at first observation, and
# the END cleanup signals only identities that still
# verify: a fixture process that exited and whose pid was
# recycled is never signalled in its replacement's place.
sub _note_pid {
    my ($pid) = @_;
    return $pid if !$pid;
    my $token = _start_token($pid);
    push @known_pairs, [ $pid, $token ] if defined $token;
    return $pid;
}

sub _start_token {
    my ($pid) = @_;
    open my $fh, '<', "/proc/$pid/stat" or return undef;
    my $stat = do { local $/; <$fh> };
    close $fh;
    return undef if !$stat;
    my $rp = rindex( $stat, ')' );
    return undef if $rp < 0;
    my @f = split ' ', substr( $stat, $rp + 2 );
    return $f[19];
}

sub _alive {
    my ( $pid, $token ) = @_;
    return 0 if !$pid;
    open my $fh, '<', "/proc/$pid/stat" or return 0;
    my $stat = do { local $/; <$fh> };
    close $fh;
    return 0 if !$stat;
    my $rp = rindex( $stat, ')' );
    return 0 if $rp < 0;
    my @f = split ' ', substr( $stat, $rp + 2 );
    # A zombie is a dead process: it keeps its stat and
    # its start token until its parent reaps it, and a
    # serve spawned by this file is this process's own
    # child, so an exited master would otherwise read as
    # standing for as long as the file runs.
    return 0 if $f[0] eq 'Z';
    return 0 if !defined $f[19];
    return 1 if !defined $token;
    return $f[19] eq $token ? 1 : 0;
}

sub _pair {
    my ( $pid, $name ) = @_;
    my $token = _start_token($pid);
    push @known_pairs, [ $pid, $token ] if defined $token;
    return [ $pid, $token, $name ];
}

sub _wait_dead {
    my ( $pairs, $bound ) = @_;
    my $deadline = time() + $bound;
    while ( time() < $deadline ) {
        my @alive = grep { _alive( $_->[0], $_->[1] ) } @$pairs;
        return if !@alive;
        Time::HiRes::sleep(0.25);
    }
    return;
}

sub _judge_dead {
    my ( $label, $pairs, $bound ) = @_;
    _wait_dead( $pairs, $bound || 10 );
    my @alive = grep { _alive( $_->[0], $_->[1] ) } @$pairs;
    ok( !@alive, $label )
      or diag( 'still standing: ' . join( ', ', map { $_->[2] . ' (pid ' . $_->[0] . ')' } @alive ) );
    return !@alive;
}

sub _judge_alive {
    my ( $label, $pairs ) = @_;
    my @gone = grep { !_alive( $_->[0], $_->[1] ) } @$pairs;
    ok( !@gone, $label )
      or diag( 'missing: ' . join( ', ', map { $_->[2] . ' (pid ' . $_->[0] . ')' } @gone ) );
    return !@gone;
}

sub _perl5lib {
    my @dirs;
    for my $d ( File::Spec->catdir( $REPO, 'lib' ),
        File::Spec->catdir( $REPO, 'blib', 'lib' ),
        File::Spec->catdir( $REPO, 'blib', 'arch' ),
        File::Spec->catdir( $REPO, 'local', 'lib', 'perl5' ) )
    {
        push @dirs, $d if -d $d;
    }
    push @dirs, split( /:/, $ENV{PERL5LIB} || q{} );
    return join( ':', @dirs );
}

sub _child_env {
    my ( $home, %extra ) = @_;
    return {
        HOME     => $home,
        PERL5LIB => _perl5lib(),
        PATH     => $ENV{PATH} || '/usr/bin:/bin',
        %extra,
    };
}

sub _spawn_cli {
    my ( $home, $log, @args ) = @_;
    my $pid = spawn(
        [ $PERL, '-I' . File::Spec->catdir( $REPO, 'lib' ),
          '-I' . File::Spec->catdir( $REPO, 'blib', 'lib' ),
          '-I' . File::Spec->catdir( $REPO, 'blib', 'arch' ),
          File::Spec->catfile( $REPO, 'bin', 'd2' ), @args ],
        { env => _child_env($home), stdout => $log, stderr => $log, process_group => 1 }
    );
    _note_pid($pid);
    return $pid;
}

sub _spawn_self {
    my ( $home, $log, %mode_env ) = @_;
    my $pid = spawn(
        [ $PERL, '-I' . File::Spec->catdir( $REPO, 'lib' ),
          '-I' . File::Spec->catdir( $REPO, 'blib', 'lib' ),
          '-I' . File::Spec->catdir( $REPO, 'blib', 'arch' ),
          File::Spec->rel2abs( File::Spec->catfile( $Bin, '1123-serve-stop-spawned-trees.t' ) ) ],
        { env => _child_env( $home, %mode_env ), stdout => $log, stderr => $log, process_group => 1 }
    );
    _note_pid($pid);
    return $pid;
}

sub _await_exit {
    my ( $pid, $bound ) = @_;
    my $deadline = time() + $bound;
    while ( time() < $deadline ) {
        return 1 if process_exited($pid);
        Time::HiRes::sleep(0.25);
    }
    return process_exited($pid) ? 1 : 0;
}

sub _run_form {
    my ( $home, $tag, @args ) = @_;
    my $log = File::Spec->catfile( $home, 'wscratch', "form-$tag.log" );
    my $pid = _spawn_cli( $home, $log, @args );
    my $done = _await_exit( $pid, 180 );
    my $status;
    if ($done) {
        # The exit status is part of the form's evidence: a
        # CLI form that returns having rejected the request
        # is not the same event as one that carried it out,
        # so the status is reaped and returned beside the
        # completion flag for callers that judge the form.
        $status = eval { wait_process($pid) };
    }
    else {
        eval { terminate_process( $pid, 'KILL' ) };
        diag("form @args did not return inside 180 seconds");
    }
    return wantarray ? ( $done, $status ) : $done;
}

sub _http_status {
    my ($port) = @_;
    require IO::Socket::INET;
    require IO::Select;
    my $sock = IO::Socket::INET->new(
        PeerHost => '127.0.0.1', PeerPort => $port, Proto => 'tcp', Timeout => 3 );
    return 0 if !$sock;
    $sock->autoflush(1);
    print {$sock} "GET / HTTP/1.1\r\nHost: 127.0.0.1:$port\r\nConnection: close\r\n\r\n";
    # The socket timeout covers the connect only, so the
    # status line is read under its own deadline: a peer
    # that accepts and stays silent must not block the
    # readiness polls past the bound their callers set.
    my $sel      = IO::Select->new($sock);
    my $deadline = time() + 3;
    my $line     = q{};
    while ( $line !~ /\n/ ) {
        my $remain = $deadline - time();
        last if $remain <= 0;
        last if !$sel->can_read($remain);
        my $buf;
        my $n = sysread( $sock, $buf, 1024 );
        last if !defined $n || $n == 0;
        $line .= $buf;
    }
    close $sock;
    return $line =~ /200/ ? 1 : 0;
}

sub _await_http {
    my ( $port, $bound ) = @_;
    my $deadline = time() + $bound;
    while ( time() < $deadline ) {
        return 1 if _http_status($port);
        Time::HiRes::sleep(0.5);
    }
    return 0;
}

sub _masters {
    my %found;
    for my $dir ( glob('/proc/[0-9]*') ) {
        open my $fh, '<', "$dir/cmdline" or next;
        my $cmd = <$fh>;
        close $fh;
        next if !$cmd;
        $cmd =~ s/\0/ /g;
        if ( $cmd =~ /^starman master/ ) {
            my ($pid) = $dir =~ m{/(\d+)$};
            $found{$pid} = 1;
        }
    }
    return \%found;
}

sub _children_of {
    my ($ppid) = @_;
    my @kids;
    for my $dir ( glob('/proc/[0-9]*') ) {
        open my $fh, '<', "$dir/stat" or next;
        my $stat = do { local $/; <$fh> };
        close $fh;
        next if !$stat;
        my $rp = rindex( $stat, ')' );
        next if $rp < 0;
        my @f = split ' ', substr( $stat, $rp + 2 );
        push @kids, $1 if $f[1] == $ppid && $dir =~ m{/(\d+)$};
    }
    return @kids;
}

sub _ppid_of {
    my ($pid) = @_;
    open my $fh, '<', "/proc/$pid/stat" or return undef;
    my $stat = do { local $/; <$fh> };
    close $fh;
    return undef if !$stat;
    my $rp = rindex( $stat, ')' );
    return undef if $rp < 0;
    my @f = split ' ', substr( $stat, $rp + 2 );
    return $f[1];
}

sub _cmdline_of {
    my ($pid) = @_;
    open my $fh, '<', "/proc/$pid/cmdline" or return q{};
    my $cmd = <$fh>;
    close $fh;
    return q{} if !$cmd;
    $cmd =~ s/\0/ /g;
    return $cmd;
}

sub _collectors {
    my ($home) = @_;
    my @found;
    for my $dir ( glob('/proc/[0-9]*') ) {
        open my $fh, '<', "$dir/cmdline" or next;
        my $cmd = <$fh>;
        close $fh;
        next if !$cmd;
        $cmd =~ s/\0/ /g;
        next if $cmd !~ /^d2 collector/;
        if ($home) {
            open my $ef, '<', "$dir/environ" or next;
            my $env = do { local $/; <$ef> };
            close $ef;
            next if !$env;
            $env =~ s/\0/\n/g;
            next if $env !~ /^HOME=\Q$home\E$/m;
        }
        my ($pid) = $dir =~ m{/(\d+)$};
        push @found, $pid;
    }
    return @found;
}

sub _start_serve {
    my ( $home, $port, $workers, $tag, %opts ) = @_;
    my $before = _masters();
    my $log = File::Spec->catfile( $home, 'wscratch', "serve-$tag.log" );
    my @args = ( 'serve', '--host', '127.0.0.1', '--port', $port, '--workers', $workers );
    push @args, '--foreground' if $opts{foreground};
    my $cli = _spawn_cli( $home, $log, @args );
    my $ready = _await_http( $port, 120 );
    my $master;
    if ($ready) {
        # Identification polls briefly: the process-table
        # scan and the serve's own state record settle at
        # different moments, and either can lag the HTTP
        # readiness by seconds under load. Another master
        # starting anywhere on the box inside the window
        # must not be adopted as this serve's, and descent
        # from the CLI process cannot settle it - a
        # detached serve is reparented away from its CLI
        # before identification runs.
        my $deadline = time() + 30;
        while ( !defined $master && time() < $deadline ) {
            my $after = _masters();
            my @new = grep { !$before->{$_} } keys %$after;
            if ( @new == 1 ) { $master = $new[0]; last; }
            # The serve's own record: the pid the fixture
            # home's web state names is a worker of this
            # serve, so the master is that pid's parent.
            # The state is this home's, keyed to its own
            # runtime, and its port must be the port this
            # serve was started on.
            my $state = _web_state($home);
            if ( $state && $state->{pid} && $state->{port} && $state->{port} == $port ) {
                my $parent = _ppid_of( $state->{pid} );
                if ( $parent && grep { $_ == $parent } @new ) { $master = $parent; last; }
                if ( $parent && _alive( $parent, _start_token($parent) ) ) {
                    $master = $parent;
                    last;
                }
            }
            Time::HiRes::sleep(0.5);
        }
        if ( defined $master ) {
            _note_pid($master);
        }
        else {
            # Identification failed: the serve is stopped
            # again through its own CLI form rather than
            # left standing to answer the next section's
            # readiness on the shared port, and the staging
            # is reported not ready.
            diag("serve $tag: master identification unverifiable inside 30 seconds");
            _run_form( $home, "$tag-ident-stop", 'stop' );
            $ready = 0;
        }
    }
    return ( $ready, $master, $cli );
}

sub _web_state {
    my ($home) = @_;
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::JSON;
    my $paths = eval { Developer::Dashboard::PathRegistry->new( home => $home ) };
    return undef if !$paths;
    my $file = File::Spec->catfile( $paths->state_root, 'web.json' );
    open my $fh, '<', $file or return undef;
    my $text = do { local $/; <$fh> };
    close $fh;
    my $state = eval { Developer::Dashboard::JSON::json_decode( $text || q{} ) };
    return ( $state && ref $state eq 'HASH' ) ? $state : undef;
}

sub _descendants_of {
    my ($root) = @_;
    my %seen;
    my @queue = ($root);
    while (@queue) {
        my $p = shift @queue;
        for my $kid ( _children_of($p) ) {
            next if $seen{$kid}++;
            push @queue, $kid;
        }
    }
    return \%seen;
}

sub _census_pairs {
    my ( $home, $case ) = @_;
    my $file = File::Spec->catfile( $home, 'census', "$case.txt" );
    my @pairs;
    if ( open my $fh, '<', $file ) {
        while ( my $line = <$fh> ) {
            if ( $line =~ /^(\S+) (\d+)\s*$/ ) {
                push @pairs, _pair( $2, "$case:$1" );
            }
        }
        close $fh;
    }
    return \@pairs;
}

sub _await_census {
    my ( $home, $case, $want, $bound ) = @_;
    my $deadline = time() + ( $bound || 30 );
    while ( time() < $deadline ) {
        my $pairs = _census_pairs( $home, $case );
        return $pairs if @$pairs >= $want;
        Time::HiRes::sleep(0.25);
    }
    return _census_pairs( $home, $case );
}

sub _drive_ajax {
    my ( $home, $port, $file, $query, $case, $want ) = @_;
    # The handlers write to one census file per case for
    # the whole run, so a drive reads only the pids that
    # are new since its own snapshot: pairs from an earlier
    # section are dead or another section's, and judging
    # them would judge the wrong set.
    my $prior = _census_pairs( $home, $case );
    my %seen = map { $_->[0] => 1 } @$prior;
    my $out = File::Spec->catfile( $home, 'wscratch', "ajax-$case.out" );
    my $log = File::Spec->catfile( $home, 'wscratch', "ajax-$case.log" );
    my $url = "http://127.0.0.1:$port/ajax/$file" . ( $query ? "?$query" : q{} );
    my $pid = _spawn_self( $home, $log,
        DD1123_CHILD => 'httpdrive', DD1123_URL => $url, DD1123_OUT => $out );
    my $pairs    = [];
    my $deadline = time() + 60;
    while ( time() < $deadline ) {
        my $all = _census_pairs( $home, $case );
        $pairs = [ grep { !$seen{ $_->[0] } } @$all ];
        last if @$pairs >= $want;
        Time::HiRes::sleep(0.25);
    }
    return ( $pid, $pairs );
}

sub _ws_pairs {
    my ( $file, $case ) = @_;
    my @pairs;
    if ( open my $fh, '<', $file ) {
        while ( my $line = <$fh> ) {
            if ( $line =~ /^family (\d+) (\d+)/ ) {
                push @pairs, _pair( $1, "$case:P" ), _pair( $2, "$case:C" );
            }
        }
        close $fh;
    }
    return \@pairs;
}

sub _drive_ws {
    my ( $home, $wsport, $identity, $case, $user, $tag ) = @_;
    # The driver's census file is named for the section as
    # well as the case, so one section's family lines can
    # never satisfy another section's staging.
    my $name   = $tag ? "$tag-$case" : $case;
    my $census = File::Spec->catfile( $home, 'wscratch', "ws-$name.txt" );
    my $log    = File::Spec->catfile( $home, 'wscratch', "ws-$name.log" );
    my $pid    = _spawn_self(
        $home, $log,
        DD1123_CHILD    => 'wsdrive',
        DD1123_HOME     => $home,
        DD1123_PORT     => $wsport,
        DD1123_IDENTITY => $identity,
        DD1123_CENSUS   => $census,
        DD1123_USER     => $user || 'ws-helper',
        DD1123_HOLD     => 900,
    );
    my $deadline = time() + 150;
    my $pairs    = [];
    while ( time() < $deadline ) {
        $pairs = _ws_pairs( $census, $case );
        last if @$pairs >= 2;
        Time::HiRes::sleep(0.25);
    }
    return ( $pid, $pairs, $census );
}

sub _stop_quietly {
    my ($home) = @_;
    _run_form( $home, 'cleanup', 'stop' );
    return 1;
}

# The companion warm-up: a throwaway status subscription
# driven until its first frame lands, so every section
# stages against a companion that is already streaming -
# the condition the census staged under. The serve's own
# readiness is its web port; the companion binds its port
# after that, and under load the gap runs to minutes, so
# the driver retries its handshake from inside and the
# warm-up waits for the one driver's first frame.
my $warmup_seq = 0;

sub _await_companion {
    my ( $home, $wsport ) = @_;
    # Every warm-up invocation gets its own census path:
    # a shared one lets a later warm-up read the previous
    # driver's first-frame line as its own readiness and
    # kill the new driver before it has even connected.
    $warmup_seq++;
    my $census = File::Spec->catfile( $home, 'wscratch', "ws-warmup-$warmup_seq.txt" );
    my $log    = File::Spec->catfile( $home, 'wscratch', "ws-warmup-$warmup_seq.log" );
    my $pid    = _spawn_self(
        $home, $log,
        DD1123_CHILD    => 'wsdrive',
        DD1123_HOME     => $home,
        DD1123_PORT     => $wsport,
        DD1123_IDENTITY => 'ws:cmd@d2.ws.status',
        DD1123_CENSUS   => $census,
        DD1123_USER     => 'warmup',
        DD1123_HOLD     => 900,
    );
    # The wait is bounded and it speaks while it waits.
    # The proof harness kills a file after 180 seconds
    # without output, and the companion's start can lag
    # minutes behind the serve's staging (the driver's own
    # handshake retry runs to 280 seconds for exactly that
    # reason), so a silent wait of any length near the lag
    # either trips the harness on a healthy run or fails
    # the premise on a slow one - proof 664 hung the first
    # way, and this file's first cured run failed the
    # second way at a flat 120 seconds. The shape that
    # holds both: the poll runs in slices under a 240
    # second bound (inside the driver's retry horizon, so
    # the driver is still trying when the wait gives up),
    # and each slice prints a heartbeat, so the harness
    # sees a live file making a live wait, never silence.
    my $frame;
    my $waited = 0;
    while ( $waited < 240 ) {
        $frame = _await_frame1( $census, 20 );
        last if defined $frame;
        $waited += 20;
        diag("warm-up: the status frame has not arrived after $waited seconds; the driver is still retrying")
          if $waited < 240;
    }
    eval { kill 'KILL', $pid };
    if ( !defined $frame ) {
        # The driver's log is the evidence for why no
        # frame arrived: it is named and carried into the
        # failure output, so the stall reports itself
        # instead of repeating as a hang.
        diag("the warm-up driver produced no frame within the bound; its log stands at $log");
        if ( open my $lfh, '<', $log ) {
            my @lines = <$lfh>;
            close $lfh;
            diag("warm-up driver log line: $_") for @lines;
        }
        else {
            diag("the warm-up driver log could not be read: $!");
        }
    }
    return defined $frame ? 1 : 0;
}

sub _kill_pairs {
    my ($pairs) = @_;
    for my $p (@$pairs) {
        kill 'KILL', $p->[0] if _alive( $p->[0], $p->[1] );
    }
    return 1;
}

# ----------------------------------------------------------------
# The form sections: the full standing set against one serve,
# judged after one form, exactly as the census staged it.
# ----------------------------------------------------------------

my @AJAX_SET = (
    [ 'tree.pl',          q{}, 'tree',          3 ],
    [ 'leaf.pl',          q{}, 'leaf',          1 ],
    [ 'two.pl',           q{}, 'two',           2 ],
    [ 'deep.pl',          q{}, 'deep',          6 ],
    [ 'wide.pl',          q{}, 'wide',          9 ],
    [ 'stubborn-root.pl', q{}, 'stubborn-root', 2 ],
    [ 'stubborn-child.pl', q{}, 'stubborn-child', 2 ],
    [ 'escapee.pl',       q{}, 'escapee',       3 ],
    [ 'daemon.pl',        q{}, 'daemon',        2 ],
    [ 'orphan.pl',        q{}, 'orphan',        2 ],
    [ 'detached.pl',      q{}, 'detached',      1 ],
    [ 'slowterm.pl',      q{}, 'slowterm',      2 ],
);

sub _form_section {
    my (%a) = @_;
    my ( $home, $port, $wsport ) = @a{ 'home', 'port', 'wsport' };
    my $tag = $a{tag};
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 14, $tag );
    ok( $ready, "$tag: the serve starts" );
    return if !$ready;
    ok( _await_companion( $home, $wsport ),
        "$tag: the companion answered the warm-up subscription" );
    my @workers = $master ? _children_of($master) : ();
    my $serve_pairs = [
        ( $master ? _pair( $master, "$tag:master" ) : () ),
        map { _pair( $_, "$tag:worker" ) } @workers
    ];
    my $collector_pairs = [ map { _pair( $_, "$tag:collector" ) } _collectors($home) ];

    if ( $a{pre} ) { $a{pre}->( $home, $port, $wsport, $master ); }

    my %case_pairs;
    my @drivers;
    for my $row (@AJAX_SET) {
        my ( $file, $query, $case, $want ) = @$row;
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, $file, $query, $case, $want );
        push @drivers, $dpid;
        $case_pairs{$case} = $pairs;
        ok( @$pairs >= $want, "$tag: the $case Ajax set is staged" )
          or diag( "staged " . scalar(@$pairs) . " of $want pids for $case" );
    }
    {
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'single.pl',
            "singleton=cs-$tag", 'single', 3 );
        push @drivers, $dpid;
        $case_pairs{single} = $pairs;
        ok( @$pairs >= 3, "$tag: the singleton Ajax set is staged" );
    }
    my %ws_case;
    for my $spec ( [ 'wsk1', 'fam1', 'u1' ], [ 'wsk3', 'prod3', 'u3' ], [ 'wsk4', 'prod4', 'u4' ] ) {
        my ( $skill, $case, $user ) = @$spec;
        my ( $dpid, $pairs ) = _drive_ws( $home, $wsport, "ws:cmd\@$skill.parent", $case, $user, $tag );
        push @drivers, $dpid;
        $ws_case{$case} = $pairs;
        ok( @$pairs >= 2, "$tag: the $case producer family is staged" );
    }
    {
        my ( $d1, $pairs, $census ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk2.parent', 'shared', 'u2a', $tag );
        my ( $d2, $pairs2 ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk2.parent', 'shared2', 'u2b', $tag );
        push @drivers, $d1, $d2;
        $ws_case{shared} = $pairs;
        ok( @$pairs >= 2, "$tag: the shared producer family is staged" );
        # The second subscription is the cell's premise,
        # not a bystander: both drivers must report the
        # SAME producer family before the form judges it,
        # or a refused or separately-spawned second
        # subscription would pass unseen.
        my ($root1) = map { $_->[0] } grep { $_->[2] =~ /:P$/ } @$pairs;
        my ($root2) = map { $_->[0] } grep { $_->[2] =~ /:P$/ } @$pairs2;
        ok( defined $root1 && defined $root2 && $root1 == $root2,
            "$tag: both subscriptions report the same producer family" );
    }
    {
        my ( $dpid, $pairs ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk5.parent', 'gen5', 'u5', $tag );
        push @drivers, $dpid;
        my @all = @$pairs;
        if ( @$pairs >= 2 ) {
            my @gc;
            my $dl = time() + 15;
            while ( time() < $dl ) {
                @gc = _children_of( $pairs->[1][0] );
                last if @gc;
                Time::HiRes::sleep(0.25);
            }
            push @all, map { _pair( $_, 'gen5:G' ) } @gc;
        }
        $ws_case{gen5} = \@all;
        ok( @all >= 3, "$tag: the three-generation producer family is staged" );
    }

    my $fresh_pairs;
    if ( $a{fresh} ) {
        my $before = _census_pairs( $home, 'leaf' );
        my %seen = map { $_->[0] => 1 } @$before;
        _drive_ajax( $home, $port, 'leaf.pl', q{}, 'leaf', 1 );
        Time::HiRes::sleep(1);
        my $after = _census_pairs( $home, 'leaf' );
        $fresh_pairs = [ grep { !$seen{ $_->[0] } } @$after ];
        ok( @$fresh_pairs >= 1, "$tag: a fresh leaf is staged by the drive" );
    }

    my $extra = $a{extra} ? $a{extra}->( $home, $port, $wsport ) : undef;

    _judge_alive( "$tag: the collector loops stand before $a{label}", $collector_pairs );
    _run_form( $home, $tag, @{ $a{args} } );
    if ( $a{restart} ) {
        my $back = _await_http( $port, 60 );
        ok( $back, "$tag: the restarted serve answers" );
    }

    my @all_dead = (
        ( map { @{ $case_pairs{$_} } } keys %case_pairs ),
        ( map { @{ $ws_case{$_} } } keys %ws_case ),
        @{ $fresh_pairs || [] },
    );
    _wait_dead( \@all_dead, 10 );
    for my $case ( sort keys %case_pairs ) {
        _judge_dead( "$tag: the $case Ajax set is terminated by $a{label}",
            $case_pairs{$case}, 0 );
    }
    for my $case ( sort keys %ws_case ) {
        _judge_dead( "$tag: the $case producer family is terminated by $a{label}",
            $ws_case{$case}, 0 );
    }
    if ($fresh_pairs) {
        _judge_dead( "$tag: a one-second-old Ajax process is terminated by $a{label}",
            $fresh_pairs, 0 );
    }
    _judge_dead( "$tag: the serve's own processes are terminated by $a{label}",
        $serve_pairs, 10 );
    if ( $a{web} ) {
        _judge_alive( "$tag: the collectors stand untouched by $a{label}", $collector_pairs );
    }
    else {
        _judge_dead( "$tag: the collector loops are terminated by $a{label}",
            $collector_pairs, 10 );
    }
    if ($extra) { $extra->(); }
    if ( $a{post} ) { $a{post}->( $home, $port, $wsport ); }

    for my $dpid (@drivers) { eval { kill 'KILL', $dpid }; }
    _kill_pairs( \@all_dead );
    _kill_pairs($serve_pairs) if !$a{restart};
    _stop_quietly($home) if _http_status($port);
    return 1;
}

# ----------------------------------------------------------------
# Main body
# ----------------------------------------------------------------

$WSK_BODY{wsk6} = $WSK_TICKS;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
_write_fixtures($home);
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port   = Local::WebSocketProbe::free_port();
my $wsport = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $wsport } );

sub _descendants {
    my ($root) = @_;
    my %seen;
    my @queue = ($root);
    while (@queue) {
        my $p = shift @queue;
        next if $seen{$p}++;
        push @queue, _children_of($p);
    }
    delete $seen{$root};
    return \%seen;
}

my $raw_seq = 0;

sub _spawn_ws_raw {
    my ( $h, $wp, $identity, $case, $user ) = @_;
    # Per-invocation census paths, as in _await_companion:
    # a case name repeats across sections, and a later
    # driver must never be judged on an earlier one's
    # lines.
    $raw_seq++;
    my $census = File::Spec->catfile( $h, 'wscratch', "ws-$case-$raw_seq.txt" );
    my $log    = File::Spec->catfile( $h, 'wscratch', "ws-$case-$raw_seq.log" );
    my $pid    = _spawn_self(
        $h, $log,
        DD1123_CHILD    => 'wsdrive',
        DD1123_HOME     => $h,
        DD1123_PORT     => $wp,
        DD1123_IDENTITY => $identity,
        DD1123_CENSUS   => $census,
        DD1123_USER     => $user,
        DD1123_HOLD     => 900,
    );
    return ( $pid, $census );
}

sub _await_frame1 {
    my ( $census, $bound ) = @_;
    my $deadline = time() + ( $bound || 40 );
    while ( time() < $deadline ) {
        if ( open my $fh, '<', $census ) {
            while ( my $line = <$fh> ) {
                if ( $line =~ /^frame1: (.*)$/ ) { close $fh; return $1; }
            }
            close $fh;
        }
        Time::HiRes::sleep(0.25);
    }
    return undef;
}

# The bystander runtime: a second home with its own serve,
# standing across the first form section. It is created in
# this process, not in a child: a fixture home is registered
# with the harness steward against its creator's life, so a
# home made by a short-lived child would be released when
# that child exits, before the parent ever serves from it.
my $by_port = Local::WebSocketProbe::free_port();
my $by_home = Local::WebSocketProbe::make_home();
_write_fixtures($by_home);
# The bystander home is deliberately NOT configured in
# this process: the paths registry is a per-process
# singleton bound to the first home it reads, so a second
# paths_and_config here would return the first home's
# paths and a config write meant for the bystander would
# land in the first home's file - including its websocket
# port, which the first home's serve and drivers would
# then disagree on. The bystander needs no websocket
# staging, so its companion keeps the port its own init
# gave it.
my $by_pairs;
if ($by_home) {
    my ( $ready, $bymaster, $bycli ) = _start_serve( $by_home, $by_port, 2, 'bystander' );
    # The bystander serve is left to settle before the
    # first form section starts its own serve: two serves
    # booting their workers at the same moment starve each
    # other on a small box, and the companion of a starved
    # serve answers its first handshake minutes late, which
    # is a staging artefact, not the behaviour under pin.
    Time::HiRes::sleep(20) if $ready;
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ajax( $by_home, $by_port, 'tree.pl', q{}, 'tree', 3 );
        $by_pairs = $pairs;
        _judge_alive( 'bystander: the other runtime\'s Ajax tree stands before this home\'s forms',
            $by_pairs );
    }
}

my $premise = sub {
    my ( $h, $p, $wp, $master ) = @_;
    my $before = _descendants($master);
    my ( $d1, $c1 ) = _spawn_ws_raw( $h, $wp, 'ws:cmd@d2.ws.status', 'prem-status', 'pu1' );
    my ( $d2, $c2 ) = _spawn_ws_raw( $h, $wp, 'ws:collectors', 'prem-collectors', 'pu2' );
    my $frame1 = _await_frame1($c1);
    my $frame2 = _await_frame1($c2);
    ok( defined $frame1 && defined $frame2,
        'premise: both internal subscriptions are answered' );
    Time::HiRes::sleep(2);
    my $after = _descendants($master);
    my @new = grep { !$before->{$_} } keys %$after;
    ok( !@new, 'premise: the internal status and collectors producers spawn no process' )
      or diag( 'new descendants: ' . join( ', ', @new ) );
    my $refused;
    for my $attempt ( 1, 2 ) {
        my ( $d3, $c3 ) = _spawn_ws_raw( $h, $wp, 'ws:cmd@nosuch.parent',
            "prem-nosuch$attempt", "pu3$attempt" );
        my $deadline = time() + 20;
        while ( time() < $deadline && !$refused ) {
            if ( open my $fh, '<', $c3 ) {
                while ( my $line = <$fh> ) { $refused = $1 if $line =~ /^refused: (.*)$/; }
                close $fh;
            }
            Time::HiRes::sleep(0.25) if !$refused;
        }
        eval { kill 'KILL', $d3 };
        last if $refused;
    }
    ok( defined $refused,
        'premise: an unknown command subscription is refused and spawns nothing' );
    eval { kill 'KILL', $d1, $d2 };
    return 1;
};

my $bystander_post = sub {
    _judge_alive( 'bystander: the other runtime\'s Ajax tree stands untouched through this home\'s stop',
        $by_pairs ) if $by_pairs;
    ok( _http_status($by_port), 'bystander: the other runtime\'s serve still answers' );
    return 1;
};

_form_section(
    home => $home, port => $port, wsport => $wsport,
    tag => 'stop', label => 'd2 stop', args => ['stop'],
    restart => 0, web => 0, fresh => 1, pre => $premise, post => $bystander_post,
);
if ($by_home) {
    _stop_quietly($by_home);
    _kill_pairs($by_pairs) if $by_pairs;
}

# After the stop: a restart with nothing running starts
# clean, and that serve carries the grace and stale-record
# cells.
{
    my $done = _run_form( $home, 'a2-restart', 'restart',
        '--host', '127.0.0.1', '--port', $port, '--workers', 14 );
    ok( $done && _await_http( $port, 60 ),
        'a restart with nothing running starts a clean serve' );
    ok( _await_companion( $home, $wsport ),
        'grace: the companion answered the warm-up subscription' );
    my ( $dpid, $pairs ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk1.parent', 'grace', 'gu1', 'grace' );
    ok( @$pairs >= 2, 'grace: the producer family is staged' );
    my $grace_t0 = time();
    eval { kill 'KILL', $dpid };
    Time::HiRes::sleep(5);
    # The cell's claim is that the STOP, not the grace,
    # terminates the family, so the family is re-asserted
    # alive immediately before the form and the whole
    # judgement is bounded inside the thirty-second
    # no-listener grace: a stop that returns after the
    # grace has expired proves nothing, and the cell says
    # so instead of passing on the idle cleanup's work.
    _judge_alive( 'grace: the producer family still stands immediately before the stop', $pairs );
    _run_form( $home, 'a2-stop', 'stop' );
    ok( time() - $grace_t0 < 30,
        'grace: the stop completed inside the no-listener grace window' );
    my $grace_left = 30 - ( time() - $grace_t0 );
    _judge_dead( 'a producer inside its no-listener grace is terminated by d2 stop, not left to the grace',
        $pairs, $grace_left > 1 ? $grace_left : 1 );
}
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'stale' );
    ok( $ready, 'stale record: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'tree.pl', q{}, 'tree', 3 );
        _kill_pairs($pairs);
        Time::HiRes::sleep(1);
        my $decoy_log = File::Spec->catfile( $home, 'wscratch', 'decoy.log' );
        my $decoy = _spawn_self( $home, $decoy_log,
            DD1123_CHILD => 'sleeper', DD1123_HOLD => 300, DD1123_TITLE => 'd2 ajax: decoy' );
        my $decoy_pair = _pair( $decoy, 'stale:decoy' );
        _run_form( $home, 'stale-stop', 'stop' );
        _judge_alive( 'a standing decoy is not signalled by a stop acting on a stale spawn record',
            [$decoy_pair] );
        eval { kill 'KILL', $decoy };
    }
}

my $orphan_pairs;
my $restart_extra = sub {
    my ( $h, $p, $wp ) = @_;
    my ( $dpid, $pairs ) = _drive_ws( $h, $wp, 'ws:cmd@wsk6.parent', 'orphanfam', 'ou1', 'restartx' );
    $orphan_pairs = $pairs;
    return sub {
        _judge_dead( 'restart: the subscription family is terminated by the restart itself, never orphaned to the new serve',
            $orphan_pairs, 0 );
    };
};
my $restart_post = sub {
    my ( $h, $p, $wp ) = @_;
    # Exactly one new leaf is requested and the drive's
    # own new pairs are the identity judged afterwards:
    # asking for the historical count plus one could
    # never be satisfied by one leaf and burned the
    # drive's whole bound on every run, and re-reading
    # the census afterwards could hand the alive
    # judgement an empty list to pass on.
    my ( undef, $leaf_pair ) = _drive_ajax( $h, $p, 'leaf.pl', q{}, 'leaf', 1 );
    ok( @$leaf_pair == 1, 'collector scope: the leaf process is staged' );
    my $col_pairs = [ map { _pair( $_, 'scope:collector' ) } _collectors($h) ];
    _judge_alive( 'collector scope: the collector loops stand before the collector stop',
        $col_pairs );
    _run_form( $h, 'b-collector-stop', 'collector', 'stop' );
    _judge_dead( 'collector scope: d2 collector stop terminates the collectors', $col_pairs, 10 );
    _judge_alive( 'collector scope: the web serve\'s Ajax process stands untouched', $leaf_pair );
    ok( _http_status($p), 'collector scope: the web serve still answers' );
    _kill_pairs($leaf_pair);
    if ($orphan_pairs) {
        Time::HiRes::sleep(40);
        _judge_dead( 'restart: forty seconds on, past the grace and a margin, the restarted-away family stays terminated',
            $orphan_pairs, 0 );
    }
    return 1;
};

_form_section(
    home => $home, port => $port, wsport => $wsport,
    tag => 'restart', label => 'd2 restart',
    args => [ 'restart', '--host', '127.0.0.1', '--port', $port, '--workers', 14 ],
    restart => 1, web => 0, fresh => 1, extra => $restart_extra, post => $restart_post,
);

my $stopweb_post = sub {
    my ( $h, $p, $wp ) = @_;
    my $decoy_log = File::Spec->catfile( $h, 'wscratch', 'decoy2.log' );
    my $decoy = _spawn_self( $h, $decoy_log, DD1123_CHILD => 'sleeper', DD1123_HOLD => 300 );
    my $decoy_pair = _pair( $decoy, 'noop:decoy' );
    my ( $done, $status ) = _run_form( $h, 'c-stopweb-again', 'stop', 'web' );
    ok( $done && defined $status && $status == 0,
        'a second d2 stop web returns as a clean no-op' );
    _judge_alive( 'a second d2 stop web signals nothing', [$decoy_pair] );
    eval { kill 'KILL', $decoy };
    return 1;
};

_form_section(
    home => $home, port => $port, wsport => $wsport,
    tag => 'stopweb', label => 'd2 stop web', args => [ 'stop', 'web' ],
    restart => 0, web => 1, post => $stopweb_post,
);

_form_section(
    home => $home, port => $port, wsport => $wsport,
    tag => 'restartweb', label => 'd2 restart web',
    args => [ 'restart', 'web', '--host', '127.0.0.1', '--port', $port, '--workers', 14 ],
    restart => 1, web => 1,
);

# A stop issued during a restart.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'overlap' );
    ok( $ready, 'overlap: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'tree.pl', q{}, 'tree', 3 );
        # A stubborn tree stands beside the judged one so
        # the restart's own stop phase has a kill ladder
        # to climb and stays pending for a measurable
        # window: a bare sleep before issuing the stop
        # proved nothing, since a restart that completed
        # inside it leaves the stop running against the
        # replacement serve and the old tree's death is
        # then the restart's own work, not the overlap's.
        my ( undef, $stub_pairs ) = _drive_ajax( $home, $port, 'stubborn-root.pl', q{}, 'stubborn-root', 2 );
        my $rlog = File::Spec->catfile( $home, 'wscratch', 'overlap-restart.log' );
        my $rpid = _spawn_cli( $home, $rlog, 'restart',
            '--host', '127.0.0.1', '--port', $port, '--workers', 4 );
        Time::HiRes::sleep(0.5);
        ok( !process_exited($rpid),
            'overlap: the restart is still in flight when the stop is issued' );
        _run_form( $home, 'overlap-stop', 'stop' );
        _await_exit( $rpid, 60 );
        _judge_dead( 'a stop issued during a restart still terminates the Ajax tree',
            $pairs, 10 );
        _stop_quietly($home) if _http_status($port);
        _kill_pairs($pairs);
        _kill_pairs($stub_pairs);
    }
}

# A tree whose child is born inside the stop window:
# the root acknowledges readiness with its census line
# first, and the child is created by the root's own TERM
# handler, so the birth is caused by the stop itself and
# cannot be missed by it. The earlier shape - a child
# forked on a timer - could be pre-empted by the stop
# killing the root before the fork, leaving an empty
# census for the death judgement to pass on.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'late' );
    ok( $ready, 'late child: the serve staged' );
    if ($ready) {
        my $out = File::Spec->catfile( $home, 'wscratch', 'ajax-late.out' );
        my $log = File::Spec->catfile( $home, 'wscratch', 'ajax-late.log' );
        my $dpid = _spawn_self( $home, $log,
            DD1123_CHILD => 'httpdrive',
            DD1123_URL   => "http://127.0.0.1:$port/ajax/spawn-late.pl",
            DD1123_OUT   => $out );
        my $root_pairs = _await_census( $home, 'spawn-late', 1, 30 );
        ok( @$root_pairs >= 1, 'late child: the root acknowledges readiness before the stop' );
        _run_form( $home, 'late-stop', 'stop' );
        my $pairs = _await_census( $home, 'spawn-late', 2, 30 );
        ok( @$pairs >= 2, 'late child: the child was born inside the stop window' );
        _judge_dead( 'a child born inside the stop window is terminated with its root',
            $pairs, 10 );
        _kill_pairs($pairs);
    }
}

# The natural endings: a direct signal to a foreground
# serve's master, where no control side runs - arm one's
# handler path alone.
for my $sig_spec ( [ 'TERM', 'term' ], [ 'INT', 'int' ] ) {
    my ( $sig, $tag ) = @$sig_spec;
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, "fg-$tag", foreground => 1 );
    ok( $ready && $master, "fg-$tag: the foreground serve staged" );
    if ( $ready && $master ) {
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'tree.pl', q{}, 'tree', 3 );
        my ( $wdpid, $wfam ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk1.parent',
            "fg$tag", "fu-$tag", "fg-$tag" );
        ok( @$wfam >= 2, "fg-$tag: the producer family is staged" );
        my $master_pair = _pair( $master, "fg-$tag:master" );
        kill $sig, $master;
        _judge_dead( "a direct $sig ends the foreground serve", [$master_pair], 10 );
        _judge_dead( "a direct $sig terminates the Ajax tree through the serve's own teardown",
            $pairs, 10 );
        _judge_dead( "a direct $sig terminates the producer family through the serve's own teardown",
            $wfam, 10 );
        _kill_pairs($pairs);
        _kill_pairs($wfam);
        _stop_quietly($home) if _http_status($port);
    }
}

# The second signal: the cell judges only the serve's
# immediate exit. The trees' survival on a direct second
# signal is the documented cost of the escape hatch,
# recorded on the ticket and in this file's POD: requiring
# the teardown on the very path that exists for a wedged
# teardown would defeat it.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'fg-second', foreground => 1 );
    ok( $ready && $master, 'second signal: the foreground serve staged' );
    if ( $ready && $master ) {
        # The staged tree is a stubborn one, whose root
        # ignores TERM: the web-end cash-out then polls
        # its full TERM window before the KILL step, so
        # the teardown is measurably still pending one
        # second into the first signal. With an ordinary
        # tree the teardown can complete inside the sleep
        # and the second signal is never sent at all,
        # leaving the escape hatch it exists to judge
        # unexercised and unrecorded.
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'stubborn-root.pl', q{}, 'stubborn-root', 2 );
        my $master_pair = _pair( $master, 'fg-second:master' );
        kill 'TERM', $master;
        Time::HiRes::sleep(1);
        ok( _alive( $master, $master_pair->[1] ),
            'second signal: the teardown is still pending one second into the first signal' );
        kill 'TERM', $master if _alive( $master, $master_pair->[1] );
        _judge_dead( 'a second signal during the teardown takes the immediate exit',
            [$master_pair], 5 );
        diag('the tree on the second-signal path is not judged: its survival there is the documented cost of the escape hatch');
        _kill_pairs($pairs);
        _stop_quietly($home) if _http_status($port);
    }
}

# The singleton re-engagement, ruled in as the spawn
# record's own discipline: a fresh drive of a name whose
# recorded worker fails start-token validation respawns.
# Staged as the census staged it - the recorded worker is
# killed out of band, and the same name is driven again.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'reengage' );
    ok( $ready, 're-engagement: the serve staged' );
    if ($ready) {
        ok( _await_companion( $home, $wsport ),
            're-engagement: the companion answered the warm-up subscription' );
        my $prior = _census_pairs( $home, 'single' );
        my %prior = map { $_->[0] => 1 } @$prior;
        my $out1 = File::Spec->catfile( $home, 'wscratch', 'ajax-reengage1.out' );
        my $log1 = File::Spec->catfile( $home, 'wscratch', 'ajax-reengage1.log' );
        my $d1 = _spawn_self( $home, $log1,
            DD1123_CHILD => 'httpdrive',
            DD1123_URL   => "http://127.0.0.1:$port/ajax/single.pl?singleton=cs-reengage",
            DD1123_OUT   => $out1 );
        my $set1 = [];
        {
            my $deadline = time() + 40;
            while ( time() < $deadline ) {
                my $all = _census_pairs( $home, 'single' );
                $set1 = [ grep { !$prior{ $_->[0] } } @$all ];
                last if @$set1 >= 3;
                Time::HiRes::sleep(0.25);
            }
        }
        ok( @$set1 >= 3, 're-engagement: the singleton tree is staged' );
        my ($root) = grep { $_->[2] eq 'single:A' } @$set1;
        ok( $root, 're-engagement: the singleton root is identified' );
        if ($root) {
            # The recorded worker is the titled process the
            # serve spawned for the name: it runs the file
            # itself, so the census's first line is the
            # worker's own pid, and it is the worker's
            # death the record must survive.
            my $target = $root;
            if ( _cmdline_of( $root->[0] ) !~ /^d2 ajax:/ ) {
                my $worker = _ppid_of( $root->[0] );
                if ( $worker && _cmdline_of($worker) =~ /^d2 ajax:/ ) {
                    $target = [ $worker, _start_token($worker), 'single:W' ];
                }
            }
            kill 'KILL', $target->[0] if _alive( $target->[0], $target->[1] );
            Time::HiRes::sleep(1);
            _judge_dead( 're-engagement: the recorded worker is dead before the re-drive',
                [$target], 5 );
            require Developer::Dashboard::PathRegistry;
            my $re_paths = Developer::Dashboard::PathRegistry->new( home => $home );
            my $re_record = File::Spec->catfile( $re_paths->state_root, 'ajax-spawns',
                "$target->[0].record" );
            ok( -f $re_record,
                're-engagement: the spawn record stands after the worker is killed' );
            # The baseline for the re-drive is the whole
            # census as it stands immediately before the
            # second request - the earlier sections' rows
            # included. Filtering against only the first
            # drive's own set let those historical rows
            # satisfy the count before the re-drive had
            # spawned anything.
            my $base_all = _census_pairs( $home, 'single' );
            my %base = map { $_->[0] => 1 } @$base_all;
            my $out2 = File::Spec->catfile( $home, 'wscratch', 'ajax-reengage2.out' );
            my $log2 = File::Spec->catfile( $home, 'wscratch', 'ajax-reengage2.log' );
            my $d2 = _spawn_self( $home, $log2,
                DD1123_CHILD => 'httpdrive',
                DD1123_URL   => "http://127.0.0.1:$port/ajax/single.pl?singleton=cs-reengage",
                DD1123_OUT   => $out2 );
            my $deadline = time() + 30;
            my @new;
            while ( time() < $deadline ) {
                my $all = _census_pairs( $home, 'single' );
                @new = grep { !$base{ $_->[0] } } @$all;
                last if @new >= 3;
                Time::HiRes::sleep(0.25);
            }
            ok( @new >= 3,
                'a fresh drive of a singleton name whose recorded worker is gone respawns its worker' )
              or diag( 'new pids after the re-drive: ' . scalar(@new) );
            _kill_pairs( \@new );
        }
        _stop_quietly($home);
        _kill_pairs($set1);
    }
}

# The cross-generation singleton shape, ruled in as one
# more cell on the delivery adjudication: the first serve
# spawns the singleton, its recorded worker is killed out
# of band, the first serve ends with the record
# unnoticed, and a second serve on the same home drives
# the same name. The spawn record's discipline is judged
# across the generation boundary.
#
# The record is staged stale in fact, not in name: the
# worker and its whole tree are killed out of band, and
# the first serve is then ended hard, with a KILL, so no
# stop path runs and nothing cashes the record out - the
# earlier shape stopped the first serve normally, and
# that stop consumed the record, leaving the second
# drive facing no stale record at all. The record's
# survival is asserted before the second serve starts
# and again immediately before its drive. Staged this
# way at master the shape respawns, as do the
# kill-after-boot and adopt-then-kill orderings tried
# against it, so the cell stands as the guard for that
# discipline; the census staging's one stall observation
# did not reproduce under any of them.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'xgen1' );
    ok( $ready, 'cross-generation: the first serve staged' );
    if ($ready) {
        ok( _await_companion( $home, $wsport ),
            'cross-generation: the companion answered the warm-up subscription' );
        my ( undef, $set1 ) = _drive_ajax( $home, $port, 'single.pl',
            'singleton=cs-xgen', 'single', 3 );
        ok( @$set1 >= 3, 'cross-generation: the first serve singleton tree is staged' );
        my ($root) = grep { $_->[2] eq 'single:A' } @$set1;
        ok( $root, 'cross-generation: the singleton root is identified' );
        if ($root) {
            # The recorded worker runs the file itself: the
            # census's first line is the worker's own pid
            # and it carries the ajax title; the spawn
            # record is filed under that pid.
            ok( _cmdline_of( $root->[0] ) =~ /^d2 ajax:/,
                'cross-generation: the recorded worker is identified' )
              or diag( 'file process cmdline: ' . _cmdline_of( $root->[0] ) );
            my $worker_pair = $root;
            require Developer::Dashboard::PathRegistry;
            my $xg_paths = Developer::Dashboard::PathRegistry->new( home => $home );
            my $record_file = File::Spec->catfile( $xg_paths->state_root, 'ajax-spawns',
                "$worker_pair->[0].record" );
            ok( defined $record_file && -f $record_file,
                'cross-generation: the spawn record stands under the first serve' );
            # The worker and its whole tree die out of band:
            # the worker is the set's own first line.
            _kill_pairs($set1);
            Time::HiRes::sleep(1);
            # The first serve ends hard: its descendants
            # are gathered first so nothing of it lingers,
            # then the master takes a KILL and no stop
            # path runs on the record.
            my $desc = _descendants_of($master);
            my @desc_pairs = map { [ $_, _start_token($_), 'xgen:desc' ] } keys %$desc;
            kill 'KILL', $master if _alive( $master, _start_token($master) );
            _kill_pairs( \@desc_pairs );
            _await_exit( $cli, 10 );
            ok( defined $record_file && -f $record_file,
                'cross-generation: the stale record survives the first serve ending unnoticed' );
            my $port2 = Local::WebSocketProbe::free_port();
            my ( $ready2, $master2, $cli2 ) = _start_serve( $home, $port2, 4, 'xgen2' );
            ok( $ready2, 'cross-generation: the second serve staged' );
            if ($ready2) {
                ok( defined $record_file && -f $record_file,
                    'cross-generation: the stale record stands immediately before the second drive' );
                my ( undef, $set2 ) = _drive_ajax( $home, $port2, 'single.pl',
                    'singleton=cs-xgen', 'single', 3 );
                ok( @$set2 >= 3,
                    'cross-generation: a name whose recorded worker died under a previous serve respawns under the next' )
                  or diag( 'new pids under the second serve: ' . scalar(@$set2) );
                _kill_pairs($set2);
            }
            _stop_quietly($home) if _http_status($port2);
        }
        _kill_pairs($set1);
    }
}

# The token-source cell, from Q's finding on the record
# arm: the record's start token was read from the Linux
# process table only, so where that source is absent the
# arm wrote no record and was silently inactive. The
# adjudicated fix routes the token through the
# collector's portable creation-epoch source - the
# source that reads the process table through its
# configurable root and falls back to the start time ps
# reports where the table does not exist - honouring
# that root, and the record keeps its starttime field
# carrying the epoch. The cell stages the primary
# source absent by pointing every procfs root at an
# empty directory for the process that serves the Ajax
# request, on its own fixture home so the record
# directory holds only this drive's records. As the
# branch stands, the token path reads the literal
# process table and is deaf to the staging: a record is
# written, but its starttime is the raw start-time
# ticks, which the token judgement below exposes. On
# the fix the same staging must produce a record whose
# starttime is the worker's creation epoch from the
# fallback, and that record must still validate at a
# cash-out run with the root standing at its real
# place.
{
    my $tk_home = Local::WebSocketProbe::make_home();
    _write_fixtures($tk_home);
    my $tk_port = Local::WebSocketProbe::free_port();
    my $empty   = File::Spec->catdir( $tk_home, 'wscratch', 'empty-procfs' );
    make_path($empty);
    my $log = File::Spec->catfile( $tk_home, 'wscratch', 'ajaxstaged.log' );
    my $driver = _spawn_self( $tk_home, $log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $tk_home,
        DD1123_PROCFS_ROOT => $empty,
        DD1123_AJAX        => 'tree.pl' );
    my $pairs = _await_census( $tk_home, 'tree', 3, 90 );
    ok( @$pairs >= 3, 'token source: the staged Ajax tree stands' );
    require Developer::Dashboard::PathRegistry;
    my $tk_paths = Developer::Dashboard::PathRegistry->new( home => $tk_home );
    my $dir = File::Spec->catdir( $tk_paths->state_root, 'ajax-spawns' );
    my @records;
    if ( opendir my $dh, $dir ) {
        @records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @records == 1,
        'token source: a spawn record is written for the staged worker with the primary source absent' )
      or diag( 'records standing: ' . scalar(@records) );
    my %rec;
    if ( @records == 1 ) {
        my $file = File::Spec->catfile( $dir, $records[0] );
        if ( open my $fh, '<', $file ) {
            while ( my $line = <$fh> ) {
                chomp $line;
                $rec{$1} = $2 if $line =~ /\A(pid|pgid|starttime|root|singleton)=(.*)\z/;
            }
            close $fh;
        }
    }
    my $epoch;
    if ( $rec{pid} ) {
        require Developer::Dashboard::CollectorRunner;
        my $oracle = bless {}, 'Developer::Dashboard::CollectorRunner';
        local $Developer::Dashboard::CollectorRunner::PROCFS_ROOT = $empty;
        $epoch = $oracle->_process_creation_epoch_posix( $rec{pid} );
    }
    ok( defined $rec{starttime}
          && $rec{starttime} =~ /\A\d+\z/
          && defined $epoch
          && $rec{starttime} eq int($epoch),
        'token source: the record starttime is the standing worker creation epoch from the portable source' )
      or diag( 'record starttime: '
          . ( defined $rec{starttime} ? $rec{starttime} : 'none' )
          . '; portable creation epoch: '
          . ( defined $epoch ? $epoch : 'none' ) );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    _judge_alive( 'token source: the staged tree survives its spawner', $pairs );
    my ( $ready, $master, $cli ) = _start_serve( $tk_home, $tk_port, 2, 'token' );
    ok( $ready, 'token source: the cash-out serve staged' );
    if ($ready) {
        _run_form( $tk_home, 'token-stop', 'stop' );
        _judge_dead( 'token source: the recorded tree is terminated at the cash-out',
            $pairs, 30 );
        _stop_quietly($tk_home) if _http_status($tk_port);
    }
    _kill_pairs($pairs);
}

# The failed-listing cell, from the blocking concern on
# the token delta: the cash-out's no-table guard covers
# the root's absence, but a root that stands while its
# stat cannot be read, or carries no boot-time line,
# yields an empty listing the cash-out cannot tell from
# a true one. Against that empty listing every record
# classifies as gone, the group signal goes out
# unvalidated, and the record is consumed - the outcome
# the boundary exists to prevent. The cell stages a
# recorded tree standing, then drives the cash-out
# in-process under a staged root whose stat carries no
# boot-time line (the unreadable-stat shape follows the
# same path: no boot time can be established, so the
# listing comes back empty), and judges that nothing is
# signalled and no record is consumed. The in-process
# drive is the same staging the token cell uses for the
# write side: the root is a package variable with no
# external hook, so it cannot be staged for a separate
# CLI process.
{
    my $fl_home = Local::WebSocketProbe::make_home();
    _write_fixtures($fl_home);
    my $fl_log = File::Spec->catfile( $fl_home, 'wscratch', 'ajaxstaged-fl.log' );
    my $driver = _spawn_self( $fl_home, $fl_log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $fl_home,
        DD1123_PROCFS_ROOT => '/proc',
        DD1123_AJAX        => 'tree.pl' );
    my $pairs = _await_census( $fl_home, 'tree', 3, 90 );
    ok( @$pairs >= 3, 'failed listing: the recorded tree is staged' );
    require Developer::Dashboard::PathRegistry;
    my $fl_paths = Developer::Dashboard::PathRegistry->new( home => $fl_home );
    my $dir = File::Spec->catdir( $fl_paths->state_root, 'ajax-spawns' );
    my @records;
    if ( opendir my $dh, $dir ) {
        @records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @records == 1, 'failed listing: the spawn record stands before the cash-out' )
      or diag( 'records standing: ' . scalar(@records) );
    my $record_file = @records == 1 ? File::Spec->catfile( $dir, $records[0] ) : undef;
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    my $badroot = File::Spec->catdir( $fl_home, 'wscratch', 'bad-procfs' );
    make_path($badroot);
    _write( File::Spec->catfile( $badroot, 'stat' ),
        "cpu  1 0 1 1 0 0 0 0 0 0\nintr 0\nctxt 0\nprocesses 1\nprocs_running 1\n" );
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::RuntimeManager;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $fl_paths );
    my $rm = bless { files => $files }, 'Developer::Dashboard::RuntimeManager';
    {
        local $Developer::Dashboard::RuntimeManager::PROCFS_ROOT = $badroot;
        $rm->_terminate_recorded_ajax_trees;
    }
    # A signal the cash-out did send needs its moment to
    # land before survival is judged: the cash-out's own
    # wait reads the same failed listing and returns at
    # once, so judging immediately would read a signalled
    # tree as standing.
    Time::HiRes::sleep(3);
    _judge_alive( 'failed listing: nothing is signalled against a listing that failed',
        $pairs );
    ok( defined $record_file && -f $record_file,
        'failed listing: no record is consumed against a listing that failed' );
    _kill_pairs($pairs);
}

# The escapee-plus-slow-exit cell, from CodeRabbit
# finding 4903465775, accepted on staged evidence: the
# cash-out's standing check and KILL gate read only the
# fresh process walks, never the pid and start-token
# pairs the initial census retained. A child that moves
# itself into its own process group at birth and then
# survives the TERM on a slow exit - its handler sleeps
# two minutes, far past every window in the cash-out -
# reparents to init when the root dies at the TERM step,
# and from that moment no fresh walk rooted at the
# worker, its group or its children can reach it: the
# standing check turns false, the KILL step is skipped,
# and the record is unlinked while the child runs. The
# cell stages exactly that combination through a real
# serve and a real stop, and judges the child terminated
# at the KILL step from the retained pair, and the
# record consumed only when nothing of its set stands.
{
    my $es_home = Local::WebSocketProbe::make_home();
    _write_fixtures($es_home);
    my $es_port = Local::WebSocketProbe::free_port();
    my ( $ready, $master, $cli ) = _start_serve( $es_home, $es_port, 2, 'escslow' );
    ok( $ready, 'escapee plus slow exit: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ajax( $es_home, $es_port, 'escslow.pl', q{}, 'escslow', 2 );
        ok( @$pairs >= 2, 'escapee plus slow exit: the escaped child set is staged' );
        my ($root_pair)  = grep { $_->[2] eq 'escslow:A' } @$pairs;
        my ($child_pair) = grep { $_->[2] eq 'escslow:B' } @$pairs;
        require Developer::Dashboard::PathRegistry;
        my $es_paths = Developer::Dashboard::PathRegistry->new( home => $es_home );
        my $record_file = $root_pair
          ? File::Spec->catfile( $es_paths->state_root, 'ajax-spawns',
            "$root_pair->[0].record" )
          : undef;
        my $record_seen = 0;
        if ( defined $record_file ) {
            my $rdl = time() + 15;
            while ( time() < $rdl ) {
                if ( -f $record_file ) { $record_seen = 1; last; }
                Time::HiRes::sleep(0.25);
            }
        }
        ok( $record_seen,
            'escapee plus slow exit: the spawn record stands before the stop' );
        my $es_started = time();
        _run_form( $es_home, 'escslow-stop', 'stop' );
        _judge_dead( 'escapee plus slow exit: the root dies at the TERM step',
            $root_pair ? [$root_pair] : [], 10 );
        my $es_left = 30 - ( time() - $es_started );
        $es_left = 1 if $es_left < 1;
        _judge_dead(
            'escapee plus slow exit: the child that escaped the group and outlasts the TERM window is terminated at the KILL step',
            $child_pair ? [$child_pair] : [], $es_left );
        my $child_alive = $child_pair && _alive( $child_pair->[0], $child_pair->[1] );
        ok( $child_alive
              ? ( defined $record_file && -f $record_file )
              : ( defined $record_file && !-f $record_file ),
            'escapee plus slow exit: the record is consumed only when nothing of its set stands'
        );
        _kill_pairs($pairs);
        _stop_quietly($es_home) if _http_status($es_port);
    }
}

# The companion-start-failure cell, adjudicated accepted
# on staged evidence: the web process registers its
# companion teardown as the server's close hook only
# after the companion has started, so when the
# companion's start throws - here its port is occupied
# before the serve starts - the hook is never
# registered, and a signal-driven close of a foreground
# serve runs no teardown at all: the recorded saved-page
# trees the web-end sequence exists to terminate are
# left standing. The cell occupies the companion's port,
# starts a foreground serve, stages a recorded tree over
# the web side (which never needed the companion), sends
# the master a direct TERM, and judges the recorded
# trees terminated by the close.
{
    require IO::Socket::INET;
    my $ear = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => $wsport, Proto => 'tcp',
        Listen => 5, ReuseAddr => 0 );
    ok( $ear, 'companion-start failure: the companion port is occupied before the serve starts' );
    if ($ear) {
        my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'compfail', foreground => 1 );
        ok( $ready && $master, 'companion-start failure: the foreground serve staged' );
        if ( $ready && $master ) {
            my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'tree.pl', q{}, 'tree', 3 );
            ok( @$pairs >= 3, 'companion-start failure: the recorded Ajax tree is staged' );
            my $master_pair = _pair( $master, 'compfail:master' );
            kill 'TERM', $master;
            _judge_dead( 'companion-start failure: a direct TERM ends the foreground serve',
                [$master_pair], 15 );
            _judge_dead(
                'companion-start failure: the recorded saved-page trees are terminated by the close even though the companion never started',
                $pairs, 30 );
            _kill_pairs($pairs);
            _stop_quietly($home) if _http_status($port);
        }
        close $ear;
    }
}

# The duplicate-TERM cell, adjudicated accepted on
# staged evidence: one stop can reach the same master by
# three sends in sequence - the saved pid, the listener
# list for the serve's port, and the title-pattern send
# - and nothing dedupes them, so the master is delivered
# the TERM once per route. The cell stages a fixture
# master that satisfies all three routes at once: it
# stands under the web process title, listens on the
# serve's port, and is the pid the fixture home's web
# state records; its TERM handler counts each delivery
# in a file and it otherwise stands until the stop's
# kill ladder ends it. One stop must deliver exactly one
# TERM.
{
    my $fm_home = Local::WebSocketProbe::make_home();
    _write_fixtures($fm_home);
    my $fm_port = Local::WebSocketProbe::free_port();
    my $count_file = File::Spec->catfile( $fm_home, 'wscratch', 'fakemaster-count.txt' );
    my $ready_file = File::Spec->catfile( $fm_home, 'wscratch', 'fakemaster-ready.txt' );
    my $fm_log     = File::Spec->catfile( $fm_home, 'wscratch', 'fakemaster.log' );
    my $fm_pid     = _spawn_self( $fm_home, $fm_log,
        DD1123_CHILD => 'fakemaster',
        DD1123_PORT  => $fm_port,
        DD1123_COUNT => $count_file,
        DD1123_READY => $ready_file );
    my $fm_ready = 0;
    {
        my $dl = time() + 30;
        while ( time() < $dl ) {
            if ( -f $ready_file ) { $fm_ready = 1; last; }
            Time::HiRes::sleep(0.25);
        }
    }
    ok( $fm_ready, 'duplicate TERM: the fixture master stands listening under the web title' );
    if ($fm_ready) {
        require Developer::Dashboard::PathRegistry;
        require Developer::Dashboard::JSON;
        my $fm_paths = Developer::Dashboard::PathRegistry->new( home => $fm_home );
        make_path( $fm_paths->state_root );
        _write(
            File::Spec->catfile( $fm_paths->state_root, 'web.json' ),
            Developer::Dashboard::JSON::json_encode(
                { pid => $fm_pid + 0, port => $fm_port + 0, host => '127.0.0.1' } ) );
        _run_form( $fm_home, 'dupterm-stop', 'stop' );
        my $deliveries = 0;
        if ( open my $cf, '<', $count_file ) { $deliveries++ while <$cf>; close $cf; }
        is( $deliveries, 1,
            'duplicate TERM: one stop delivers exactly one TERM to the master across the saved pid, the listener list and the title-pattern send' )
          or diag("TERM deliveries recorded: $deliveries");
    }
    eval { kill 'KILL', $fm_pid };
}

# The zone-shifted token cell, ahead of the fix for
# CodeRabbit finding 4903789157 on PageRuntime: with the
# primary source absent, the token comes from the ps
# fallback, whose lstart the reader parses as UTC while
# ps prints it in the local zone - so a spawn under a
# shifted zone writes a token off by exactly the zone
# offset, and at a cash-out whose rows come from the
# primary source the record classifies recycled and the
# tree is left standing. The cell stages the token
# write under a zone thirteen hours east, through the
# token cell's own driver with a zone added, and judges
# the recorded tree terminated at a cash-out run with
# the root and the zone in their real places.
{
    my $zn_home = Local::WebSocketProbe::make_home();
    _write_fixtures($zn_home);
    my $zn_empty = File::Spec->catdir( $zn_home, 'wscratch', 'empty-procfs' );
    make_path($zn_empty);
    my $zn_log = File::Spec->catfile( $zn_home, 'wscratch', 'ajaxstaged-zn.log' );
    my $driver = _spawn_self( $zn_home, $zn_log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $zn_home,
        DD1123_PROCFS_ROOT => $zn_empty,
        DD1123_AJAX        => 'tree.pl',
        DD1123_TZ          => 'Pacific/Auckland' );
    my $pairs = _await_census( $zn_home, 'tree', 3, 90 );
    ok( @$pairs >= 3, 'zone token: the recorded tree is staged' );
    require Developer::Dashboard::PathRegistry;
    my $zn_paths = Developer::Dashboard::PathRegistry->new( home => $zn_home );
    my $zn_dir = File::Spec->catdir( $zn_paths->state_root, 'ajax-spawns' );
    my @zn_records;
    if ( opendir my $dh, $zn_dir ) {
        @zn_records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @zn_records == 1, 'zone token: a spawn record is written for the staged worker' )
      or diag( 'records standing: ' . scalar(@zn_records) );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    _judge_alive( 'zone token: the staged tree survives its spawner', $pairs );
    my $zn_port = Local::WebSocketProbe::free_port();
    my ( $ready, $master, $cli ) = _start_serve( $zn_home, $zn_port, 2, 'zone' );
    ok( $ready, 'zone token: the cash-out serve staged' );
    if ($ready) {
        _run_form( $zn_home, 'zone-stop', 'stop' );
        _judge_dead( 'zone token: the recorded tree is terminated at the cash-out',
            $pairs, 30 );
        _stop_quietly($zn_home) if _http_status($zn_port);
    }
    _kill_pairs($pairs);
}

# The boot-time-shift cell, ahead of the fix for
# CodeRabbit finding 4903789162 on PageRuntime: a
# record's token and a stop's rows both ride on the
# boot time - the token from the portable source, the
# rows from the process table's own stat - so a boot
# time that shifts between the spawn and the stop (a
# settimeofday moves it, as the finding's kernel note
# records) shifts every row's start by the same amount
# and the record classifies recycled against its own
# standing worker. The cell stages a recorded tree
# under the real root, then drives the cash-out
# in-process under a staged root whose stat carries a
# boot time one hour later, its per-pid stats copied
# from the real table, and judges the recorded tree
# validated and terminated. The in-process drive is
# the failed-listing cell's staging: the root is a
# package variable with no external hook.
{
    my $bt_home = Local::WebSocketProbe::make_home();
    _write_fixtures($bt_home);
    my $bt_log = File::Spec->catfile( $bt_home, 'wscratch', 'ajaxstaged-bt.log' );
    my $driver = _spawn_self( $bt_home, $bt_log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $bt_home,
        DD1123_PROCFS_ROOT => '/proc',
        DD1123_AJAX        => 'tree.pl' );
    my $pairs = _await_census( $bt_home, 'tree', 3, 90 );
    ok( @$pairs >= 3, 'boot-time shift: the recorded tree is staged' );
    require Developer::Dashboard::PathRegistry;
    my $bt_paths = Developer::Dashboard::PathRegistry->new( home => $bt_home );
    my $bt_dir = File::Spec->catdir( $bt_paths->state_root, 'ajax-spawns' );
    my @bt_records;
    if ( opendir my $dh, $bt_dir ) {
        @bt_records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @bt_records == 1, 'boot-time shift: the spawn record stands before the cash-out' )
      or diag( 'records standing: ' . scalar(@bt_records) );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    my $sroot = File::Spec->catdir( $bt_home, 'wscratch', 'shifted-procfs' );
    make_path($sroot);
    my $boot_text = '';
    if ( open my $bf, '<', '/proc/stat' ) {
        $boot_text = do { local $/; <$bf> };
        close $bf;
    }
    $boot_text =~ s/^btime (\d+)$/ 'btime ' . ( $1 + 3600 ) /me;
    _write( File::Spec->catfile( $sroot, 'stat' ), $boot_text );
    for my $pair (@$pairs) {
        my $pdir = File::Spec->catdir( $sroot, $pair->[0] );
        make_path($pdir);
        my $stat_text = '';
        if ( open my $sf, '<', "/proc/$pair->[0]/stat" ) {
            $stat_text = do { local $/; <$sf> };
            close $sf;
        }
        _write( File::Spec->catfile( $pdir, 'stat' ), $stat_text );
    }
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::RuntimeManager;
    my $bt_files = Developer::Dashboard::FileRegistry->new( paths => $bt_paths );
    my $bt_rm = bless { files => $bt_files }, 'Developer::Dashboard::RuntimeManager';
    {
        local $Developer::Dashboard::RuntimeManager::PROCFS_ROOT = $sroot;
        $bt_rm->_terminate_recorded_ajax_trees;
    }
    _judge_dead( 'boot-time shift: the recorded tree is still validated and terminated',
        $pairs, 10 );
    _kill_pairs($pairs);
}

# The token-lookup-throw cell, ahead of the fix for
# CodeRabbit finding 4903789164 on PageRuntime: the
# record's token lookup runs outside the record
# write's protection, so a lookup that throws kills
# the request after the spawn and before the
# streaming, and the worker is left to no one's
# cleanup. The throw cannot be staged inside a whole
# request - the spawn's open3 peaks at seven free
# descriptors and holds two, while the fallback's
# capture throws only at three free or fewer, and the
# temp-file machinery validates its directory and
# falls back to a sound one - so the cell stages it
# at the record seam in the driver process, with the
# descriptor limit set for the lookup alone, and
# judges that the call returns normally; a whole
# request served in the same driver stands as the
# guard that the driver streams and ends its worker
# normally, so the seam's red cannot be read as the
# driver's own failure.
{
    my $th_home = Local::WebSocketProbe::make_home();
    _write_fixtures($th_home);
    my $th_empty = File::Spec->catdir( $th_home, 'wscratch', 'empty-procfs' );
    make_path($th_empty);
    my $th_out = File::Spec->catfile( $th_home, 'wscratch', 'ajaxthrow.out' );
    my $th_log = File::Spec->catfile( $th_home, 'wscratch', 'ajaxthrow.log' );
    my $driver = _spawn_self( $th_home, $th_log,
        DD1123_CHILD       => 'ajaxthrow',
        DD1123_HOME        => $th_home,
        DD1123_PROCFS_ROOT => $th_empty,
        DD1123_AJAX        => 'leaflet.pl',
        DD1123_OUT         => $th_out );
    my %th;
    {
        my $dl = time() + 90;
        while ( time() < $dl ) {
            if ( -f $th_out && open my $of, '<', $th_out ) {
                while ( my $line = <$of> ) {
                    chomp $line;
                    $th{$1} = $2 if $line =~ /^(status|error|worker|worker_standing|record_died|body)=(.*)$/;
                }
                close $of;
                last if defined $th{record_died};
            }
            Time::HiRes::sleep(0.25);
        }
    }
    ok( defined $th{worker}, 'token lookup throw: the staged driver ran' )
      or diag( 'driver log: ' . $th_log );
    ok( ( $th{status} || 0 ) == 200 && ( $th{error} || 'yes' ) eq 'no'
          && ( $th{body} || '' ) =~ /leaflet streamed/
          && ( $th{worker_standing} || 'yes' ) eq 'no',
        'token lookup throw: the guard request streams and its worker terminates normally in this driver' )
      or diag( 'status: ' . ( $th{status} || 'none' ) . ', error: ' . ( $th{error} || 'none' )
          . ', worker standing: ' . ( $th{worker_standing} || 'none' ) );
    ok( ( $th{record_died} || 'yes' ) eq 'no',
        'token lookup throw: a token lookup that throws does not escape the record call' )
      or diag( 'the record call threw under descriptor exhaustion staged for the lookup' );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
}

# The legacy-ordering cell, ahead of the fix for
# CodeRabbit finding 4903789167 on RuntimeManager: a
# CLI stop's own sweeps can signal a recorded worker
# before any recorded census has run - the control
# side holds no companion, so its first census is the
# cash-out at the very end of its stop, and the web
# process's own census waits behind its companion
# teardown - and a worker killed in that window takes
# the only links to its out-of-group child with it:
# the child reparents, matches no group and carries
# no marker, and every later census walks past it.
# The cell stages a singleton worker with an
# out-of-group child that re-execs itself
# marker-less, holds a live producer family open
# beside it, stops through the real CLI form, and
# judges the child terminated. The recorded limit of
# this staging, measured on this platform: the sweep
# does not in fact select the titled worker here -
# once the worker takes its title, its spawn-time
# environment markers no longer read back from its
# process entry, and the finder's title scan passes
# over a worker whose markers do not read - so the
# worker falls only to a cash-out, whose census
# still finds the child through it. The race the
# finding names is therefore judged by this cell as
# a guard on its outcome - the recorded tree's
# out-of-group child terminated by the control-form
# stop - and by the finding's own staged evidence
# for the ordering itself. The sharper staging was
# also attempted, by the route of ending the web
# first: a serve's master and workers killed hard
# with the recorded worker, its out-of-group child
# and the spawn record all standing, then the
# control stop run against that state - the worker
# and the child died together inside the stop's
# first second, felled by the control stop's own
# cash-out census through the still-standing
# worker, and the record was consumed; the sweep
# still did not select the worker. Both routes
# measure the same wall, so the guard stands.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 4, 'escord' );
    ok( $ready, 'legacy ordering: the serve staged' );
    if ($ready) {
        ok( _await_companion( $home, $wsport ),
            'legacy ordering: the companion answered the warm-up subscription' );
        my ( $dpid, $pairs ) = _drive_ajax( $home, $port, 'escord.pl',
            'singleton=cs-escord', 'escord', 2 );
        ok( @$pairs >= 2, 'legacy ordering: the singleton worker and its out-of-group child are staged' );
        my ( $wdpid, $fam ) = _drive_ws( $home, $wsport, 'ws:cmd@wsk1.parent',
            'ordfam', 'uo1', 'escord' );
        ok( @$fam >= 2, 'legacy ordering: the producer family is staged' );
        my ($child_pair) = grep { $_->[2] eq 'escord:B' } @$pairs;
        _run_form( $home, 'escord-stop', 'stop' );
        _judge_dead( 'legacy ordering: the out-of-group child is terminated by the stop',
            $child_pair ? [$child_pair] : [], 30 );
        _judge_dead( 'legacy ordering: the recorded worker is terminated by the stop',
            $pairs, 10 );
        _judge_dead( 'legacy ordering: the producer family is terminated by the stop',
            $fam, 10 );
        _kill_pairs($pairs);
        _kill_pairs($fam);
        _stop_quietly($home) if _http_status($port);
    }
}

# The newline-census cell, ahead of the fix for
# CodeRabbit finding 4903789174 on RuntimeManager: the
# process table's read takes the first line of a
# process's stat, and a process name carrying a
# newline ends that line before the name's closing
# parenthesis, so the row is dropped whole - a child
# in its own group, reachable only through the census,
# is invisible to every walk the cash-out makes. The
# cell stages a recorded tree whose out-of-group
# child renames itself with a newline, stops through
# the real CLI form, and judges the child terminated.
# The file's own stat readers read the whole stat for
# the same reason; with a first-line read the cell
# could not judge its own child.
{
    my $nl_home = Local::WebSocketProbe::make_home();
    _write_fixtures($nl_home);
    my $nl_port = Local::WebSocketProbe::free_port();
    my ( $ready, $master, $cli ) = _start_serve( $nl_home, $nl_port, 2, 'escnl' );
    ok( $ready, 'newline census: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ajax( $nl_home, $nl_port, 'escnl.pl', q{}, 'escnl', 2 );
        ok( @$pairs >= 2, 'newline census: the tree and its renamed child are staged' );
        my ($child_pair) = grep { $_->[2] eq 'escnl:B' } @$pairs;
        _run_form( $nl_home, 'escnl-stop', 'stop' );
        _judge_dead( 'newline census: the child with a newline in its name is terminated by the stop',
            $child_pair ? [$child_pair] : [], 30 );
        _judge_dead( 'newline census: the recorded worker is terminated by the stop',
            $pairs, 10 );
        _kill_pairs($pairs);
        _stop_quietly($nl_home) if _http_status($nl_port);
    }
}

# The recycled-pid cell, ahead of the fix for the
# review body's additional finding on the record
# cash-out: the passes after the first re-census and
# signal on pids alone, without revalidating the
# record's token, so a worker pid recycled inside
# the signal window admits the replacement's
# children as roots by the parent rule, and the
# record's group id can be signalled into a group
# that no longer belongs to the tree. A real
# recycling cannot be forced on this platform - the
# next-pid control is read-only here and the pid
# space is far too large to cycle - so the cell
# stages the cash-out in-process against the
# configurable process-table root, on the
# failed-listing cell's precedent: a recorded tree
# staged under the real root, the cash-out driven
# under a staged root that first copies the real
# table for the recorded pids, and a helper that
# rewrites the staged root inside the signal window
# so the worker's pid stands there under an
# unrelated process's own start token, with that
# process's child presented as the recycled pid's
# descendant. The worker itself exits at the first
# pass's signal, which was validated and is not
# judged; the cell judges the unrelated child and
# the unrelated process never signalled, and a
# validated out-of-group descendant of the real
# tree still signalled in the same cash-out.
{
    my $rc_home = Local::WebSocketProbe::make_home();
    _write_fixtures($rc_home);
    my $rc_log = File::Spec->catfile( $rc_home, 'wscratch', 'ajaxstaged-rc.log' );
    my $driver = _spawn_self( $rc_home, $rc_log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $rc_home,
        DD1123_PROCFS_ROOT => '/proc',
        DD1123_AJAX        => 'recyc.pl' );
    my $pairs = _await_census( $rc_home, 'recyc', 2, 90 );
    ok( @$pairs >= 2, 'recycled pid: the recorded tree is staged' );
    my ($w_pair) = grep { $_->[2] eq 'recyc:W' } @$pairs;
    my ($d_pair) = grep { $_->[2] eq 'recyc:D' } @$pairs;
    require Developer::Dashboard::PathRegistry;
    my $rc_paths = Developer::Dashboard::PathRegistry->new( home => $rc_home );
    my $rc_dir = File::Spec->catdir( $rc_paths->state_root, 'ajax-spawns' );
    my @rc_records;
    if ( opendir my $dh, $rc_dir ) {
        @rc_records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @rc_records == 1, 'recycled pid: the spawn record stands before the cash-out' )
      or diag( 'records standing: ' . scalar(@rc_records) );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    my $u_pid = Developer::Dashboard::GoRoutine::spawn( [ $PERL, '-e', 'sleep 600;' ], {} );
    my $c_pid = Developer::Dashboard::GoRoutine::spawn( [ $PERL, '-e', 'sleep 600;' ], {} );
    my $u_pair = [ $u_pid, _start_token($u_pid), 'recyc:U' ];
    my $c_pair = [ $c_pid, _start_token($c_pid), 'recyc:C' ];
    ok( $u_pair->[1] && $c_pair->[1],
        'recycled pid: the unrelated process and its child are staged' );
    my $sroot = File::Spec->catdir( $rc_home, 'wscratch', 'recyc-procfs' );
    make_path($sroot);
    my $boot_text = '';
    if ( open my $bf, '<', '/proc/stat' ) {
        $boot_text = do { local $/; <$bf> };
        close $bf;
    }
    _write( File::Spec->catfile( $sroot, 'stat' ), $boot_text );
    my %real_stat;
    for my $pid ( $w_pair->[0], $d_pair->[0], $u_pid, $c_pid ) {
        if ( open my $sf, '<', "/proc/$pid/stat" ) {
            $real_stat{$pid} = do { local $/; <$sf> };
            close $sf;
        }
    }
    for my $pair ( $w_pair, $d_pair ) {
        my $pdir = File::Spec->catdir( $sroot, $pair->[0] );
        make_path($pdir);
        _write( File::Spec->catfile( $pdir, 'stat' ), $real_stat{ $pair->[0] } );
    }
    my $payload = File::Spec->catdir( $rc_home, 'wscratch', 'recyc-payload' );
    {
        my $wdir = File::Spec->catdir( $payload, $w_pair->[0] );
        make_path($wdir);
        my $wstat = $real_stat{$u_pid};
        $wstat =~ s/^\d+/$w_pair->[0]/;
        _write( File::Spec->catfile( $wdir, 'stat' ), $wstat );
        my $cdir = File::Spec->catdir( $payload, $c_pid );
        make_path($cdir);
        my $cstat = $real_stat{$c_pid};
        my $rp = rindex( $cstat, ')' );
        my @f = split ' ', substr( $cstat, $rp + 2 );
        $f[1] = $w_pair->[0];
        $cstat = substr( $cstat, 0, $rp + 2 ) . join( ' ', @f ) . "\n";
        _write( File::Spec->catfile( $cdir, 'stat' ), $cstat );
    }
    my $swap_log = File::Spec->catfile( $rc_home, 'wscratch', 'recyclehelper.log' );
    my $helper = _spawn_self( $rc_home, $swap_log,
        DD1123_CHILD     => 'recyclehelper',
        DD1123_SWAP_FROM => $payload,
        DD1123_SWAP_TO   => $sroot,
        DD1123_DELAY     => 2 );
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::RuntimeManager;
    my $rc_files = Developer::Dashboard::FileRegistry->new( paths => $rc_paths );
    my $rc_rm = bless { files => $rc_files }, 'Developer::Dashboard::RuntimeManager';
    {
        local $Developer::Dashboard::RuntimeManager::PROCFS_ROOT = $sroot;
        $rc_rm->_terminate_recorded_ajax_trees;
    }
    _await_exit( $helper, 15 );
    _judge_alive( 'recycled pid: the child presented under the recycled pid is not signalled',
        [$c_pair], 5 );
    _judge_alive( 'recycled pid: the unrelated process is not signalled',
        [$u_pair], 5 );
    _judge_dead( 'recycled pid: the validated out-of-group descendant is still signalled',
        $d_pair ? [$d_pair] : [], 10 );
    _kill_pairs( [ $w_pair, $d_pair ] );
    _kill_pairs( [ $u_pair, $c_pair ] );
}

# The wait loop's own admission, judged by timing,
# ahead of the fix for the same finding's first
# clause: inside the cash-out's five-second window
# the re-walk admits fresh roots and targets and
# TERMs them on admission, by pid alone - so a pid
# presented to the re-walk under a recycled identity
# is signalled at the TERM step, long before the
# KILL step the revalidation belongs to. The cell
# stages the recycled cell's world (a recorded tree
# under a staged root, the table swapped inside the
# window so the worker's pid stands under an
# unrelated token with that process's child
# presented as its descendant) and adds a death
# clock: a watcher records when the presented child
# dies and when the validated TERM-ignoring
# descendant dies, the descendant's death marking
# the KILL step. A child felled well before that
# mark was felled at the TERM step, on admission.
{
    my $rc_home = Local::WebSocketProbe::make_home();
    _write_fixtures($rc_home);
    my $rc_log = File::Spec->catfile( $rc_home, 'wscratch', 'ajaxstaged-rc7.log' );
    my $driver = _spawn_self( $rc_home, $rc_log,
        DD1123_CHILD       => 'ajaxstaged',
        DD1123_HOME        => $rc_home,
        DD1123_PROCFS_ROOT => '/proc',
        DD1123_AJAX        => 'recyc.pl' );
    my $pairs = _await_census( $rc_home, 'recyc', 2, 90 );
    ok( @$pairs >= 2, 'wait-loop admission: the recorded tree is staged' );
    my ($w_pair) = grep { $_->[2] eq 'recyc:W' } @$pairs;
    my ($d_pair) = grep { $_->[2] eq 'recyc:D' } @$pairs;
    require Developer::Dashboard::PathRegistry;
    my $rc_paths = Developer::Dashboard::PathRegistry->new( home => $rc_home );
    my $rc_dir = File::Spec->catdir( $rc_paths->state_root, 'ajax-spawns' );
    my @rc_records;
    if ( opendir my $dh, $rc_dir ) {
        @rc_records = grep {/^\d+\.record\z/} readdir $dh;
        closedir $dh;
    }
    ok( @rc_records == 1, 'wait-loop admission: the spawn record stands before the cash-out' )
      or diag( 'records standing: ' . scalar(@rc_records) );
    kill 'KILL', $driver;
    _await_exit( $driver, 15 );
    my $u_pid = Developer::Dashboard::GoRoutine::spawn( [ $PERL, '-e', 'sleep 600;' ], {} );
    my $c_pid = Developer::Dashboard::GoRoutine::spawn( [ $PERL, '-e', 'sleep 600;' ], {} );
    my $u_pair = [ $u_pid, _start_token($u_pid), 'recyc:U' ];
    my $c_pair = [ $c_pid, _start_token($c_pid), 'recyc:C' ];
    ok( $u_pair->[1] && $c_pair->[1],
        'wait-loop admission: the unrelated process and its child are staged' );
    my $sroot = File::Spec->catdir( $rc_home, 'wscratch', 'recyc7-procfs' );
    make_path($sroot);
    my $boot_text = '';
    if ( open my $bf, '<', '/proc/stat' ) {
        $boot_text = do { local $/; <$bf> };
        close $bf;
    }
    _write( File::Spec->catfile( $sroot, 'stat' ), $boot_text );
    my %real_stat;
    for my $pid ( $w_pair->[0], $d_pair->[0], $u_pid, $c_pid ) {
        if ( open my $sf, '<', "/proc/$pid/stat" ) {
            $real_stat{$pid} = do { local $/; <$sf> };
            close $sf;
        }
    }
    for my $pair ( $w_pair, $d_pair ) {
        my $pdir = File::Spec->catdir( $sroot, $pair->[0] );
        make_path($pdir);
        _write( File::Spec->catfile( $pdir, 'stat' ), $real_stat{ $pair->[0] } );
    }
    my $payload = File::Spec->catdir( $rc_home, 'wscratch', 'recyc7-payload' );
    {
        my $wdir = File::Spec->catdir( $payload, $w_pair->[0] );
        make_path($wdir);
        my $wstat = $real_stat{$u_pid};
        $wstat =~ s/^\d+/$w_pair->[0]/;
        _write( File::Spec->catfile( $wdir, 'stat' ), $wstat );
        my $cdir = File::Spec->catdir( $payload, $c_pid );
        make_path($cdir);
        my $cstat = $real_stat{$c_pid};
        my $rp = rindex( $cstat, ')' );
        my @f = split ' ', substr( $cstat, $rp + 2 );
        $f[1] = $w_pair->[0];
        $cstat = substr( $cstat, 0, $rp + 2 ) . join( ' ', @f ) . "\n";
        _write( File::Spec->catfile( $cdir, 'stat' ), $cstat );
    }
    my $swap_log = File::Spec->catfile( $rc_home, 'wscratch', 'recyclehelper7.log' );
    my $helper = _spawn_self( $rc_home, $swap_log,
        DD1123_CHILD     => 'recyclehelper',
        DD1123_SWAP_FROM => $payload,
        DD1123_SWAP_TO   => $sroot,
        DD1123_DELAY     => 2 );
    my $watch_out = File::Spec->catfile( $rc_home, 'wscratch', 'watchpair.out' );
    my $watch_start = File::Spec->catfile( $rc_home, 'wscratch', 'watchpair.start' );
    my $watch_log = File::Spec->catfile( $rc_home, 'wscratch', 'watchpair.log' );
    my $watcher = _spawn_self( $rc_home, $watch_log,
        DD1123_CHILD       => 'watchpair',
        DD1123_WATCH_C     => $c_pid,
        DD1123_WATCH_D     => $d_pair ? $d_pair->[0] : 0,
        DD1123_WATCH_OUT   => $watch_out,
        DD1123_WATCH_START => $watch_start );
    require Developer::Dashboard::FileRegistry;
    require Developer::Dashboard::RuntimeManager;
    require Time::HiRes;
    my $rc_files = Developer::Dashboard::FileRegistry->new( paths => $rc_paths );
    my $rc_rm = bless { files => $rc_files }, 'Developer::Dashboard::RuntimeManager';
    _write( $watch_start, sprintf( "%.3f\n", Time::HiRes::time() ) );
    {
        local $Developer::Dashboard::RuntimeManager::PROCFS_ROOT = $sroot;
        $rc_rm->_terminate_recorded_ajax_trees;
    }
    _await_exit( $helper, 15 );
    _await_exit( $watcher, 30 );
    my %death;
    if ( open my $wf, '<', $watch_out ) {
        while ( my $line = <$wf> ) {
            $death{$1} = $2 + 0 if $line =~ /^([CD]) ([0-9.]+)/;
        }
        close $wf;
    }
    ok( defined $death{D},
        'wait-loop admission: the validated descendant was felled, marking the KILL step' )
      or diag( 'death clock: ' . join( ', ', map { "$_=$death{$_}" } keys %death ) );
    my $mark = defined $death{D} ? $death{D} : 5.0;
    ok( !defined $death{C} || $death{C} >= $mark - 1,
        'wait-loop admission: the presented child is not felled at the TERM step, before the KILL step' )
      or diag( "death clock: C at $death{C}s against the KILL mark at ${mark}s" );
    _judge_alive( 'wait-loop admission: the unrelated process is not signalled',
        [$u_pair] );
    _kill_pairs( [ $w_pair, $d_pair ] );
    _kill_pairs( [ $u_pair, $c_pair ] );
}

# The signal step's own revalidation, at unit level,
# ahead of the fix for the same review finding in its
# precise form: _signal_ajax_record checks its
# retained pairs against the listing it is given, but
# the target pairs passed in from an earlier census
# are signalled by pid alone, with no token check
# against that final listing - so a target admitted
# for a process that has since died, its pid now held
# by an unrelated process, takes the signal meant for
# the dead one. The function takes its listing as an
# argument, so the cell stages exactly that: two live
# processes admitted as targets under one token, and
# a final listing in which the first pid stands
# under a different token (the pid recycled inside
# the window) and the second still stands under the
# admitted token. The cell judges the recycled pid's
# holder never signalled, and the still-validated
# target signalled in the same call.
{
    require Developer::Dashboard::RuntimeManager;
    my $p_pid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $q_pid = Developer::Dashboard::GoRoutine::spawn(
        [ $PERL, '-e', 'sleep 600;' ], { process_group => 1 } );
    my $p_pair = [ $p_pid, _start_token($p_pid), 'signal:P' ];
    my $q_pair = [ $q_pid, _start_token($q_pid), 'signal:Q' ];
    ok( $p_pair->[1] && $q_pair->[1],
        'signal revalidation: the two target processes are staged' );
    my $admitted = $q_pair->[1];
    my $rows = [
        { pid => $p_pid, ppid => 1, pgid => $p_pid, state => 'S',
          started => $p_pair->[1] },
        { pid => $q_pid, ppid => 1, pgid => $q_pid, state => 'S',
          started => $admitted },
    ];
    my $rec = { pid => 999998, pgid => 999999, starttime => $admitted - 100 };
    my $targets = [ [ $p_pid, $admitted - 100 ], [ $q_pid, $admitted ] ];
    my $rm = bless {}, 'Developer::Dashboard::RuntimeManager';
    $rm->_signal_ajax_record( $rows, $rec, $targets, 'KILL', getpgrp() );

    # A signal in flight needs its window before a
    # survival judgement means anything: without the
    # settle, the judgement can read a process the
    # signal has already claimed but not yet felled,
    # and pass on a death already delivered.
    sleep 2;
    _judge_alive(
        'signal revalidation: a target pid recycled inside the window is not signalled on its old token',
        [$p_pair] );
    _judge_dead(
        'signal revalidation: a target still standing under its admitted token is signalled',
        [$q_pair], 5 );
    _kill_pairs( [ $p_pair, $q_pair ] );
}

# The TERM-ignoring producer family under the
# control-side stop, ahead of the fix for the shape
# the TERM investigation staged: a producer family
# whose parent ignores TERM, with a child on the
# default disposition, subscribed live against a
# detached serve. The cooperative families in the
# form sections die on the stop; this cell judges
# the same outcome for a family no TERM can fell,
# whose only road down is the companion teardown's
# escalation running inside the web process's own
# ending. The child is judged on its own first: a
# landed TERM fells it at once, so its survival past
# the form's return shows no step of the escalation
# reached the family at all. The counterweight cell
# below it sends the serve master a direct TERM and
# judges the same family terminated - green on both
# sides of the fix, so the pair localises the defect
# to the control-side route.
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 2, 'termstop' );
    ok( $ready, 'term-ignoring family: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ws( $home, $wsport,
            'ws:cmd@wsstub.parent', 'termstop', 'uterm', 'termstop' );
        ok( @$pairs >= 2, 'term-ignoring family: the producer family is staged' );
        _run_form( $home, 'termstop-stop', 'stop' );
        _judge_dead(
            'term-ignoring family: the default-TERM child is terminated by the control-side stop',
            [ $pairs->[1] ], 30 );
        _judge_dead(
            'term-ignoring family: the TERM-ignoring parent is terminated by the control-side stop',
            [ $pairs->[0] ], 30 );
        _kill_pairs($pairs);
        _stop_quietly($home) if _http_status($port);
    }
}
{
    my ( $ready, $master, $cli ) = _start_serve( $home, $port, 2, 'termsig' );
    ok( $ready, 'term-ignoring family, direct signal: the serve staged' );
    if ($ready) {
        my ( $dpid, $pairs ) = _drive_ws( $home, $wsport,
            'ws:cmd@wsstub.parent', 'termsig', 'uterm2', 'termsig' );
        ok( @$pairs >= 2,
            'term-ignoring family, direct signal: the producer family is staged' );
        my $master_pair = [ $master, _start_token($master) ];
        kill 'TERM', $master;
        _judge_dead(
            'term-ignoring family, direct signal: the family is terminated through the serve ending',
            $pairs, 30 );
        _judge_dead(
            'term-ignoring family, direct signal: the serve master is terminated',
            [$master_pair], 15 );
        _kill_pairs($pairs);
        _stop_quietly($home) if _http_status($port);
    }
}

done_testing();

__END__

=head1 NAME

t/1123-serve-stop-spawned-trees.t - the stop and restart forms terminate everything the serve spawned

=head1 PURPOSE

This file pins the behaviour of issue 343: on every stop and restart form (d2 stop, d2 restart, d2 stop web, d2 restart web, and the natural endings of a foreground serve), every process the serve spawned - the web workers, the Ajax-spawned subprocess trees, the websocket command producers and their descendants - is terminated with the serve, and a restart starts from a clean set with nothing of the old set left running. Each census case behind the ticket closes here on a judged cell, staged the way the census staged it: real serves through the real CLI against a fixture home, trees and producer families held live across the form, and survival judged by pid and start token so a recycled pid counts as terminated.

=head1 WHY IT EXISTS

The investigation behind the ticket staged 102 cases against the product as built and found one uniform gap: the stop and restart forms terminate the serve's own processes (and the collectors, on the plain forms) and nothing else the serve spawned, because no spawned set stands in any set the stop path enumerates - the Ajax spawn is registered nowhere the stop reads, and the websocket producers' teardown belongs to the companion's own shutdown paths, which the control side's stop does not drive. These pins exist so the ruled fix - the shutdown connected to the companion's teardown at the web end, and a validated spawn record with a group-plus-census reach at the Ajax end - is judged on the staged shapes themselves, including the hard ones: descendants that leave the process group, grandchildren daemonised to pid 1 before the form lands, trees whose root or request already ended, producers inside their no-listener grace, and children born inside the stop window. Two limits are recorded with the pins. On the second-signal path, the cell judges only the serve's immediate exit: the trees' survival on a direct second signal is the documented cost of the escape hatch, because requiring the teardown on the very path that exists for a wedged teardown would defeat it. And the spawn record's start-token validation cannot be staged from outside the record's own format - a pid reuse cannot be forced - so its cell judges the observable consequence, that a stop acting on a stale record signals no standing process, while the token-mismatch bite itself belongs to the record mechanism's own coverage. The token's source is pinned separately, by the token-source cell: staged with the primary source absent, the record must carry the standing worker's creation epoch from the collector's portable source in its starttime field, and that record must validate at a cash-out run with the root standing in its real place. The singleton re-engagement shape the census found is pinned here as the spawn record's own discipline, on the ticket's ruling: a fresh drive of a name whose recorded worker fails start-token validation respawns, rather than stalling on the stale record. The same discipline is judged across a serve generation: a name whose worker died under a previous serve, the death unnoticed at that serve's stop, respawns under the next serve that drives it. Six further cells pin the record's edges ahead of their fixes: a token written by the portable source's ps fallback under a shifted time zone must still validate at the stop; a boot time that shifts between the spawn and the stop must not orphan the recorded tree; a token lookup that throws must leave the spawn unharmed, the worker streamed and terminated normally; a stop's own sweeps must not orphan a recorded worker's out-of-group child by signalling the worker before any census has run; a process whose name carries a newline must stand inside the census and be terminated with its tree; and a pid recycled inside the cash-out's signal window must admit neither the replacement process nor its children to the later passes, while a validated descendant of the real tree is still reached in the same cash-out. The signal step's own half of that discipline is pinned at unit level: a target admitted from an earlier census is revalidated against the final listing before it is signalled, judged by the survival of the live process that now holds the pid. The wait window's own admissions are pinned by their timing: a presented child felled before the validated descendant's KILL-step death was signalled at the window's TERM step, on admission, without revalidation. A producer family that ignores TERM is pinned against the control-side stop on the same expectation as the cooperative families, with a direct signal to the serve master as its counterweight, so a failure names the route that bypassed the companion teardown.

=head1 WHEN TO USE

Run this file when changing the serve lifecycle: the stop and restart paths in the runtime manager, the web child's signal handling, the websocket companion's teardown, the saved-Ajax spawn and its record, or the CLI's stop and restart forms. It is also the file to extend when a new spawned set is added to the serve: the new set's tree or family belongs in the form sections' standing set.

=head1 HOW TO USE

Run it with prove from the repository root in the usual way: prove -Ilib -Iblib/lib -Iblib/arch t/1123-serve-stop-spawned-trees.t. The file builds its own fixture homes, writes its fixture Ajax handlers and websocket skills into them, starts real serves on free ports, drives real subscriptions and Ajax calls with child copies of itself, applies each form through the real CLI, and censuses the staged pids and their start tokens before and after. It is staged on Linux in this file; the other platforms carry their own cells in their own chains. A full run takes several minutes, because each form section starts a real serve.

=head1 WHAT USES IT

Nothing in the product uses this file. The release and merge proofs run it as part of the suite, and the issue 343 branch carries it as the ticket's pin set.

=head1 EXAMPLES

A form section, in outline:

    # the standing set is driven against one serve
    # the form is applied through the CLI
    # every staged pid is judged dead by pid and start token

The timing cells keep the census's staged bounds:

    # stop issued four seconds into the request
    # the child is born at eight seconds
    # both are judged dead once the stop and its bound complete

The scope guards judge the other direction:

    # a collector-scope stop leaves the web serve and its trees standing
    # a bystander runtime's serve and tree stand untouched

=cut
